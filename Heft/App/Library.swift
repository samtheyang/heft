import os
import Photos
import UIKit

/// Reads the photo library, measures it and publishes it to every screen's `Feed`. There is one for each source,
/// so every screen shows the same items and sizes. Call it from the main thread. Everything it sends arrives there too.
final class Library: NSObject, PHPhotoLibraryChangeObserver {
    enum Source {
        /// The photos and videos on the device and in the user's iCloud.
        case device
        /// Those in shared albums. They are copies and belong to no library.
        case shared
    }

    struct ScanProgress: Equatable {
        let done: Int
        let total: Int
    }

    enum Outcome {
        case done, cancelled
        case failed(String)

        var isDone: Bool {
            if case .done = self { return true }
            return false
        }
    }

    /// `access`, `scanProgress` or `sizesUnavailable` changed.
    static let statusDidChange = Notification.Name("LibraryStatusDidChange")
    /// `albums` changed.
    static let albumsDidChange = Notification.Name("LibraryAlbumsDidChange")

    /// The user changed hearts. `userInfo` holds a `FavoritesChange` under "change". Comes before Photos has answered.
    static let favoritesDidChange = Notification.Name("LibraryFavoritesDidChange")

    struct FavoritesChange {
        let ids: Set<String>
        let isFavorite: Bool
    }

    let source: Source
    /// Shared albums belong to others too, so they start out locked each time the app opens.
    var allowsChanges: Bool {
        didSet { if allowsChanges != oldValue { post(Self.statusDidChange) } }
    }
    private(set) var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var scanProgress: ScanProgress?
    /// No item has a size, although they have been asked for.
    private(set) var sizesUnavailable = false
    /// Nil until the albums have been read once.
    private(set) var albums: AlbumsSnapshot?

    var albumSort: AlbumSort {
        didSet {
            guard albumSort != oldValue else { return }
            UserDefaults.standard.set(albumSort.rawValue, forKey: source.albumSortKey)
            let wanted = albumSort
            work.async { [weak self] in
                self?.wantedAlbumSort = wanted
                self?.publishAlbums()
            }
        }
    }

    private static let log = Logger(subsystem: "app.heft.photos", category: "sizes")
    private static let batchSize = 800
    private static let chunkSize = 200
    private let work = DispatchQueue(label: "app.heft.library", qos: .userInitiated, autoreleaseFrequency: .workItem)
    /// Reading every member of every album can take long, and neither sizes nor a new sort should wait for it.
    private let albumWork = DispatchQueue(label: "app.heft.albums", qos: .userInitiated, autoreleaseFrequency: .workItem)
    /// Nothing is read before a screen asks for it, not even when the app comes back to the front.
    private var isStarted = false
    private var isObserving = false

    // MARK: Touched only on `work`.

    /// Where one feed's snapshots come from.
    private final class Outlet {
        private(set) weak var feed: Feed?
        let scope: Feed.Scope
        var wanted: Arrangement
        var published: Timeline?
        var revision = 0

        init(_ feed: Feed, _ wanted: Arrangement) {
            self.feed = feed
            self.wanted = wanted
            scope = feed.scope
        }
    }

    private enum Reload {
        case albums, everything
    }

    /// One pass over the items whose size is missing or outdated.
    private struct Scan {
        /// The read these indexes belong to. A scan stops when a newer one replaces it.
        let generation: Int
        /// Indexes still to read. The outdated ones come last.
        var queue: ArraySlice<Int>
        let outdated: Int
        let showsProgress: Bool
        var missing: Int { max(0, queue.count - outdated) }
    }

    private var outlets: [Outlet] = []
    private var items: [MediaItem] = []
    private var assets: Assets?
    /// Nil from the moment `items` is replaced until the albums have been read against the new ones.
    private var reading: AlbumReading?
    /// What `items` were read from, when they are the ones in shared albums.
    private var sharedContents: AlbumContents?
    /// Changes that came while there was no `reading` to compare them with.
    private var unchecked: [PHChange] = []
    /// Goes up every time the albums are read again. Only the newest reading counts.
    private var albumTurn = 0
    private var wantedAlbumSort: AlbumSort
    private var publishedAlbums: AlbumsSnapshot?
    private var lastPublish: UInt64 = 0
    /// Goes up every time `items` is read again.
    private var generation = 0
    private var dueReload: Reload?
    private var lastLoadSeconds = 0.0
    /// Hearts that Photos has not confirmed yet, and what they were before. Photos still says the old thing about those.
    private var unconfirmed: [String: (isFavorite: Bool, before: Bool)] = [:]
    private let sizes: SizeStore

    init(_ source: Source) {
        self.source = source
        allowsChanges = source == .device
        sizes = SizeStore(source == .device ? "sizes.heft" : "sharedSizes.heft")
        albumSort = UserDefaults.standard.string(forKey: source.albumSortKey).flatMap(AlbumSort.init) ?? .size
        wantedAlbumSort = albumSort
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didEnterBackground),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(refreshAccess),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    deinit {
        if isObserving { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    }

    func start() {
        isStarted = true
        guard access == .notDetermined else { return refreshAccess() }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshAccess() }
        }
    }

    @objc private func refreshAccess() {
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        post(Self.statusDidChange)
        guard isStarted, access == .authorized || access == .limited, !isObserving else { return }
        isObserving = true
        PHPhotoLibrary.shared().register(self)
        #if DEBUG
        if source == .device { TestAlbums.makeIfAsked() }
        #endif
        work.async { [weak self] in self?.load() }
    }

    private func post(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: self) }

    // MARK: Changes the user makes

    func delete(_ items: [MediaItem], in snapshot: Snapshot, completion: @escaping (Outcome) -> Void) {
        perform(completion) {
            PHAssetChangeRequest.deleteAssets(snapshot.assets.assets(for: items) as NSArray)
        }
    }

    /// `removal` has to be made from this snapshot. Albums go by id and items by the fetch result that the
    /// user was shown, so a change in the meantime can never make this delete anything else.
    func deleteAlbums(_ removal: AlbumRemoval, in snapshot: AlbumsSnapshot, includingItems: Bool,
                      completion: @escaping (Outcome) -> Void) {
        perform(completion) {
            let albums = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: removal.albums.map(\.id), options: nil)
            PHAssetCollectionChangeRequest.deleteAssetCollections(albums)
            guard includingItems else { return }
            let items = removal.members.map { snapshot.items[Int($0)] }
            PHAssetChangeRequest.deleteAssets(snapshot.assets.assets(for: items) as NSArray)
        }
    }

    /// Looks again at the last moment, so an album that got a photo since is left alone. Never deletes an item.
    func deleteEmptyAlbums(_ albums: [Album], completion: @escaping (Outcome) -> Void) {
        perform(completion) {
            var empty: [PHAssetCollection] = []
            PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: albums.map(\.id), options: nil)
                .enumerateObjects { album, _, _ in
                    if PHAsset.fetchAssets(in: album, options: nil).count == 0 { empty.append(album) }
                }
            PHAssetCollectionChangeRequest.deleteAssetCollections(empty as NSArray)
        }
    }

    // The changes below name items and never touch what is in them, so a thousand items that are only in iCloud
    // are as quick as one on the device. Nothing in this file may ask for a picture or a file. A test checks that.

    /// Shows at once. If Photos refuses, everything goes back to how it was.
    func setFavorite(_ isFavorite: Bool, _ items: [MediaItem], in snapshot: Snapshot, completion: @escaping (Outcome) -> Void) {
        let ids = Set(items.map(\.id))
        announce(FavoritesChange(ids: ids, isFavorite: isFavorite))
        work.async { [weak self] in
            guard let self = self else { return }
            for item in self.mark(ids, isFavorite: isFavorite) {
                self.unconfirmed[item.id] = (isFavorite, self.unconfirmed[item.id]?.before ?? item.isFavorite)
            }
        }
        perform({ [weak self, work] outcome in
            work.async { [weak self] in self?.settle(ids, isFavorite, outcome) }
            completion(outcome)
        }, {
            for asset in snapshot.assets.assets(for: items) { PHAssetChangeRequest(for: asset).isFavorite = isFavorite }
        })
    }

    func add(_ items: [MediaItem], in snapshot: Snapshot, to album: Album, completion: @escaping (Outcome) -> Void) {
        edit(album, showing: { $0.change(album.id, adding: $1, items: $2) }, items, completion) {
            album.request?.addAssets(snapshot.assets.assets(for: items) as NSArray)
        }
    }

    /// Takes items out of an album. They stay in the library, except that an item in a shared album is nowhere else.
    func remove(_ items: [MediaItem], in snapshot: Snapshot, from album: Album, completion: @escaping (Outcome) -> Void) {
        edit(album, showing: { $0.change(album.id, removing: $1, items: $2) }, items, completion) { [source] in
            let assets = snapshot.assets.assets(for: items)
            if source == .device || album.collection?.canPerform(.removeContent) == true {
                album.request?.removeAssets(assets as NSArray)
            } else {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
        }
    }

    func makeAlbum(_ title: String, holding items: [MediaItem], in snapshot: Snapshot, completion: @escaping (Outcome) -> Void) {
        perform(completion) {
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                .addAssets(snapshot.assets.assets(for: items) as NSArray)
        }
    }

    /// Shows the change first, and then makes it. iOS can still ask about a shared album, so nothing goes ahead there.
    private func edit(_ album: Album, showing change: @escaping (inout AlbumReading, Set<Int32>, [MediaItem]) -> Void, _ items: [MediaItem],
                      _ completion: @escaping (Outcome) -> Void, _ changes: @escaping () -> Void) {
        let ids = Set(items.map(\.id)), isQuick = source == .device
        if isQuick {
            work.async { [weak self] in
                guard let self = self, self.reading != nil else { return }
                let places = self.items.indices.filter { ids.contains(self.items[$0].id) }.map { Int32($0) }
                change(&self.reading!, Set(places), self.items)
                self.publishAlbums()
                self.publishFeeds { $0.scope == .album(album.id) }
            }
        }
        perform({ [weak self, work] outcome in
            completion(outcome)
            guard isQuick, !outcome.isDone else { return }
            work.async { [weak self] in self?.loadAlbums() }
        }, changes)
    }

    private func announce(_ change: FavoritesChange) {
        NotificationCenter.default.post(name: Self.favoritesDidChange, object: self, userInfo: ["change": change])
    }

    /// Returns the items whose heart this changed, as they were. On `work`, like `settle`.
    @discardableResult
    private func mark(_ ids: Set<String>, isFavorite: Bool) -> [MediaItem] {
        let places = items.indices.filter { items[$0].isFavorite != isFavorite && ids.contains(items[$0].id) }
        guard !places.isEmpty else { return [] }
        let old = places.map { items[$0] }, members = Set(places.map { Int32($0) })
        for place in places { items[place].isFavorite = isFavorite }
        reading?.changeFavorites(adding: isFavorite ? members : [], removing: isFavorite ? [] : members, items: items)
        publishFeeds { _ in true }
        publishAlbums()
        return old
    }

    private func settle(_ ids: Set<String>, _ isFavorite: Bool, _ outcome: Outcome) {
        // A heart that was tapped again since then is for the later answer to settle.
        let settled = ids.filter { unconfirmed[$0]?.isFavorite == isFavorite }
        let wrong = Set(settled.filter { unconfirmed[$0]?.before != isFavorite })
        for id in settled { unconfirmed[id] = nil }
        guard !outcome.isDone, !wrong.isEmpty else { return }
        mark(wrong, isFavorite: !isFavorite)
        DispatchQueue.main.async { [weak self] in self?.announce(FavoritesChange(ids: wrong, isFavorite: !isFavorite)) }
    }

    /// Photos runs `changes` on its own queue.
    private func perform(_ completion: @escaping (Outcome) -> Void, _ changes: @escaping () -> Void) {
        PHPhotoLibrary.shared().performChanges(changes, completionHandler: { success, error in
            let outcome: Outcome
            if success {
                outcome = .done
            } else if (error as? PHPhotosError)?.code == .userCancelled {
                outcome = .cancelled
            } else {
                outcome = .failed(reason(for: error))
            }
            DispatchQueue.main.async { completion(outcome) }
        })
    }

    // MARK: Fetching, on `work`

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        work.async { [weak self] in
            guard let self = self, let assets = self.assets, self.dueReload != .everything else { return }
            if let details = assets.fetch.flatMap({ changeInstance.changeDetails(for: $0) }), !self.follow(details, changeInstance) {
                self.schedule(.everything)
            } else if let reading = self.reading {
                guard self.dueReload == nil, reading.isChanged(by: changeInstance) else { return }
                // What is in the shared albums is all there is to read there.
                self.schedule(self.source == .shared ? .everything : .albums)
            } else {
                self.unchecked.append(changeInstance)
            }
        }
    }

    /// Takes over a change that moves nothing and touches no picture, such as new hearts. False for any other, which
    /// takes a new read of the whole library.
    private func follow(_ details: PHFetchResultChangeDetails<PHAsset>, _ change: PHChange) -> Bool {
        let before = details.fetchResultBeforeChanges, after = details.fetchResultAfterChanges
        guard details.hasIncrementalChanges, !details.hasMoves, details.insertedIndexes?.isEmpty ?? true,
              details.removedIndexes?.isEmpty ?? true, let changed = details.changedIndexes, changed.count <= 2000,
              before.count == items.count, after.count == items.count else { return false }
        var hearts: [Int: Bool] = [:]
        for index in changed {
            let asset = after.object(at: index), item = items[index]
            guard asset.nativeID == item.id, asset.creationDate == item.created, asset.duration == item.duration,
                  change.changeDetails(for: before.object(at: index))?.assetContentChanged == false else { return false }
            let isFavorite = unconfirmed[item.id]?.isFavorite ?? asset.isFavorite
            if isFavorite != item.isFavorite { hearts[index] = isFavorite }
            // Photos counts a heart as a modification. The size is still right.
            if item.reading == .current, let bytes = item.bytes { sizes.record(id: item.id, modified: asset.modificationDate, bytes: bytes) }
        }
        assets = Assets(fetch: after)
        for isFavorite in [true, false] {
            mark(Set(hearts.filter { $0.value == isFavorite }.map { items[$0.key].id }), isFavorite: isFavorite)
        }
        return true
    }

    /// Everything takes over from albums that are already due.
    private func schedule(_ reload: Reload) {
        let isWaiting = dueReload != nil
        dueReload = reload
        guard !isWaiting else { return }
        // A long iCloud sync reports changes without pause. Waiting in step with the cost of a
        // load keeps the app from spending all its time reloading.
        work.asyncAfter(deadline: .now() + max(0.3, lastLoadSeconds * 2)) { [weak self] in
            guard let self = self, let due = self.dueReload else { return }
            self.dueReload = nil
            switch due {
            case .albums: self.loadAlbums()
            case .everything: self.load()
            }
        }
    }

    private func load() {
        let start = DispatchTime.now().uptimeNanoseconds
        generation += 1
        sizes.load()
        // The newest items are the first screen of a newest-first grid, whatever comes after them.
        if assets == nil, let first = outlets.first(where: { $0.scope == .library })?.wanted,
           first.sort == .date, !first.ascending, first.grouping == .none || first.grouping.axis == .date {
            read(limit: 400)
            if items.contains(where: { first.includes($0) }) { publishFeeds { _ in true } }
        }
        read(limit: 0)
        publishFeeds { _ in true }
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized, !items.isEmpty {
            sizes.keepOnly(Set(items.map(\.id)))
        }
        lastLoadSeconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        startScan()
        loadAlbums()
    }

    /// Replaces the fetch result and everything indexed by position in it. A limited read is only for
    /// showing by date, so it leaves out what takes long and does not show there.
    private func read(limit: Int) {
        reading = nil
        unchecked = []
        guard source == .device else {
            let contents = AlbumContents(of: .shared), list = contents.assets()
            sharedContents = contents
            items = list.enumerated().map { item($1, at: $0, selfies: []) }
            assets = Assets(list: list)
            return
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.includeHiddenAssets = false
        options.fetchLimit = limit
        let result: PHFetchResult<PHAsset> = PHAsset.fetchAssets(with: options)
        let selfies = limit == 0 ? MediaCategory.selfies() : []
        var items: [MediaItem] = []
        items.reserveCapacity(result.count)
        result.enumerateObjects { (asset: PHAsset, index: Int, _: UnsafeMutablePointer<ObjCBool>) in
            items.append(self.item(asset, at: index, selfies: selfies))
        }
        self.items = items
        assets = Assets(fetch: result)
    }

    private func item(_ asset: PHAsset, at index: Int, selfies: Set<String>) -> MediaItem {
        let id = asset.nativeID
        let modified: Date? = asset.modificationDate
        let size = sizes.lookUp(id: id, modified: modified)
        return MediaItem(id: id, position: index, kind: asset.mediaType == .video ? .video : .photo,
                         category: MediaCategory(of: asset, isSelfie: selfies.contains(id)),
                         created: asset.creationDate, modified: modified, duration: asset.duration,
                         bytes: size.bytes, reading: size.reading,
                         isFavorite: unconfirmed[id]?.isFavorite ?? asset.isFavorite, isLive: asset.mediaSubtypes.contains(.photoLive))
    }

    private func loadAlbums() {
        albumTurn += 1
        let turn = albumTurn, items = self.items, known = sharedContents
        albumWork.async { [weak self, work] in
            let start = DispatchTime.now().uptimeNanoseconds
            let reading = AlbumReading(known ?? AlbumContents(of: .device), items: items)
            let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
            work.async { [weak self] in
                guard let self = self else { return }
                self.lastLoadSeconds = max(self.lastLoadSeconds, seconds)
                guard turn == self.albumTurn else { return }
                self.reading = reading
                self.publishAlbums()
                self.publishFeeds { $0.scope != .library }
                let missed = self.unchecked
                self.unchecked = []
                if self.dueReload == nil, missed.contains(where: reading.isChanged) {
                    self.schedule(self.source == .shared ? .everything : .albums)
                }
            }
        }
    }

    // MARK: Publishing

    /// Starts sending to a feed, or sends it its new arrangement. It gets every change until it is let go.
    func publish(to feed: Feed) {
        let wanted = feed.arrangement
        work.async { [weak self, weak feed] in
            guard let self = self, let feed = feed else { return }
            if let outlet = self.outlets.first(where: { $0.feed === feed }) {
                outlet.wanted = wanted
                self.publish(outlet)
            } else {
                let outlet = Outlet(feed, wanted)
                self.outlets.append(outlet)
                self.publish(outlet)
            }
        }
    }

    private func publishFeeds(where isIncluded: (Outlet) -> Bool) {
        outlets.removeAll { $0.feed == nil }
        for outlet in outlets where isIncluded(outlet) { publish(outlet) }
        lastPublish = DispatchTime.now().uptimeNanoseconds
    }

    /// Always hands over the newest assets, even when the grid has nothing to redraw.
    private func publish(_ outlet: Outlet) {
        guard let assets = assets else { return }
        var album: Album?
        if case .album(let id) = outlet.scope {
            guard let reading = reading else { return }
            album = reading.album(id: id)
            guard album != nil else { return send(.gone, to: outlet) }
        }
        let timeline = Timeline(items: items, members: album?.members, arrangement: outlet.wanted)
        let isSame = outlet.published.map { $0.arrangement == outlet.wanted && timeline.looksSame(as: $0) } ?? false
        if !isSame { outlet.revision += 1 }
        outlet.published = timeline
        send(.snapshot(Snapshot(timeline: timeline, assets: assets, revision: outlet.revision,
                                itemCount: album?.members.count ?? items.count, album: album)), to: outlet)
    }

    private func send(_ update: Feed.Update, to outlet: Outlet) {
        DispatchQueue.main.async { [weak feed = outlet.feed] in feed?.onUpdate?(update) }
    }

    private func publishAlbums() {
        guard let assets = assets, let reading = reading else { return }
        let shelf = reading.shelf(items: items, sort: wantedAlbumSort)
        let last = publishedAlbums
        let isSame = last?.shelf == shelf && last?.sort == wantedAlbumSort
        let snapshot = AlbumsSnapshot(shelf: shelf, sort: wantedAlbumSort, items: items, assets: assets,
                                      revision: (last?.revision ?? 0) + (isSame ? 0 : 1))
        publishedAlbums = snapshot
        DispatchQueue.main.async { [weak self] in
            self?.albums = snapshot
            self?.post(Self.albumsDidChange)
        }
    }

    private func setProgress(_ progress: ScanProgress?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.scanProgress != progress else { return }
            self.scanProgress = progress
            self.post(Self.statusDidChange)
        }
    }

    // MARK: Measuring

    private func startScan() {
        let (missing, outdated) = items.indexesToMeasure()
        // Shows at a glance whether saved sizes are being used. tools/smoke_test.sh reads this line.
        if source == .device { Self.log.notice("Sizes: \(self.items.count - missing.count, privacy: .public) saved, \(missing.count, privacy: .public) new, \(outdated.count, privacy: .public) changed") }
        // The first sizes go on screen at once. After that the one second pace applies.
        lastPublish = 0
        run(Scan(generation: generation, queue: (missing + outdated)[...], outdated: outdated.count,
                 showsProgress: missing.count > Self.batchSize))
    }

    /// Measures one batch off `work`, then comes back to record it. A new sort never waits for a scan.
    private func run(_ scan: Scan) {
        guard !scan.queue.isEmpty, let assets = assets else { return finishScan(measured: false) }
        setProgress(scan.showsProgress && scan.missing > 0
            ? ScanProgress(done: items.count - scan.missing, total: items.count) : nil)
        let batch = Array(scan.queue.prefix(Self.batchSize))
        let measured = batch.map { items[$0] }
        var next = scan
        next.queue = scan.queue.dropFirst(batch.count)
        DispatchQueue.global(qos: .utility).async { [weak self, work, next] in
            let sizes = Self.measure(batch, in: assets)
            work.async { [weak self] in
                guard let self = self else { return }
                guard next.generation == self.generation else { return self.keep(measured, sizes) }
                self.record(batch, sizes)
                // A whole batch without one size, and none known from before, means the system hides them.
                guard !next.queue.isEmpty, self.hasSizes else { return self.finishScan(measured: true) }
                if DispatchTime.now().uptimeNanoseconds - self.lastPublish >= 1_000_000_000 {
                    self.publishFeeds { $0.wanted.dependsOnSize }
                    self.publishAlbums()
                }
                self.sizes.saveIfDue()
                self.run(next)
            }
        }
    }

    private static func measure(_ indexes: [Int], in assets: Assets) -> [Int64?] {
        var sizes = [Int64?](repeating: nil, count: indexes.count)
        sizes.withUnsafeMutableBufferPointer { buffer in
            // Each index is written once, by one thread.
            let out = buffer
            DispatchQueue.concurrentPerform(iterations: (indexes.count + chunkSize - 1) / chunkSize) { chunk in
                autoreleasepool {
                    for i in chunk * chunkSize..<min((chunk + 1) * chunkSize, indexes.count) {
                        out[i] = AssetFiles.bytes(of: assets.asset(at: indexes[i]))
                    }
                }
            }
        }
        return sizes
    }

    private var hasSizes: Bool { items.contains { $0.bytes != nil } }

    private func record(_ indexes: [Int], _ found: [Int64?]) {
        for (index, bytes) in zip(indexes, found) {
            items[index].reading = .current
            // An old size beats none. Without a record it counts as outdated, so the next launch asks again.
            if bytes == nil, items[index].bytes != nil { continue }
            items[index].bytes = bytes
            sizes.record(id: items[index].id, modified: items[index].modified, bytes: bytes)
        }
    }

    /// The library was read again in the meantime, so the indexes mean nothing now, but the sizes do. Without
    /// this a library that keeps changing, as during a first iCloud sync, would be measured over and over.
    private func keep(_ measured: [MediaItem], _ found: [Int64?]) {
        for (item, bytes) in zip(measured, found) where bytes != nil {
            sizes.record(id: item.id, modified: item.modified, bytes: bytes)
        }
    }

    private func finishScan(measured: Bool) {
        if measured {
            publishFeeds { _ in true }
            publishAlbums()
        }
        sizes.save()
        setProgress(nil)
        let isUnavailable = !items.isEmpty && !hasSizes
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.sizesUnavailable != isUnavailable else { return }
            self.sizesUnavailable = isUnavailable
            self.post(Self.statusDidChange)
        }
    }

    @MainActor @objc private func didEnterBackground() {
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(expirationHandler: end)
        work.async { [weak self] in
            self?.sizes.save()
            DispatchQueue.main.async(execute: end)
        }
    }
}

private extension Library.Source {
    var albumSortKey: String { self == .device ? "albumSort" : "sharedAlbumSort" }
}

private extension Album {
    /// Nil when the album has been deleted in the meantime.
    var collection: PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    var request: PHAssetCollectionChangeRequest? { collection.flatMap { PHAssetCollectionChangeRequest(for: $0) } }
}
