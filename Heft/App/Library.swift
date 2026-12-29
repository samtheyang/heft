import Photos
import UIKit

/// Facts about an asset that the grid draws but never sorts by.
struct Marks: OptionSet {
    let rawValue: UInt8
    static let favorite = Marks(rawValue: 1)
    static let live = Marks(rawValue: 2)
}

/// The library at one moment. Item positions are valid only with this fetch result, so the two travel together.
struct Snapshot {
    let timeline: Timeline
    let fetch: PHFetchResult<PHAsset>
    /// Changes only when the grid would look different.
    let revision: Int
    fileprivate let marks: [Marks]
    fileprivate let ready: NSCache<NSNumber, PHAsset>

    /// May read the Photos database. Sorted by size, neighbours in the grid are far apart in the
    /// fetch result, so scrolling uses `readyAsset` and looks the rest up off the main thread.
    func asset(for item: MediaItem) -> PHAsset {
        if let ready = readyAsset(for: item) { return ready }
        let asset = fetch.object(at: item.position)
        ready.setObject(asset, forKey: NSNumber(value: item.position))
        return asset
    }

    /// Reads every missing asset in one trip to the database.
    func assets(for items: [MediaItem]) -> [PHAsset] {
        let missing = IndexSet(items.filter { readyAsset(for: $0) == nil }.map(\.position))
        if !missing.isEmpty {
            for (position, asset) in zip(missing, fetch.objects(at: missing)) {
                ready.setObject(asset, forKey: NSNumber(value: position))
            }
        }
        return items.map { asset(for: $0) }
    }

    func readyAsset(for item: MediaItem) -> PHAsset? { ready.object(forKey: NSNumber(value: item.position)) }

    func marks(for item: MediaItem) -> Marks { marks[item.position] }
}

/// Reads the photo library, measures it and publishes it in the order the user asked for.
/// Call it from the main thread. Its callbacks arrive there too.
final class Library: NSObject, PHPhotoLibraryChangeObserver {
    struct ScanProgress: Equatable {
        let done: Int
        let total: Int
    }

    enum Outcome {
        case done, cancelled
        case failed(String)
    }

    var onSnapshot: ((Snapshot) -> Void)?
    var onStatus: (() -> Void)?
    private(set) var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var scanProgress: ScanProgress?
    private(set) var sizesUnavailable = false

    var arrangement: Arrangement {
        didSet {
            guard arrangement != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(arrangement), forKey: Self.arrangementKey)
            let wanted = arrangement
            work.async { [weak self] in
                self?.wanted = wanted
                self?.publish()
            }
        }
    }

    private static let arrangementKey = "arrangement"
    private static let batchSize = 800
    private static let chunkSize = 200
    private let work = DispatchQueue(label: "app.heft.library", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var isObserving = false

    // MARK: Touched only on `work`.

    private var wanted: Arrangement
    private var fetch: PHFetchResult<PHAsset>?
    private var items: [MediaItem] = []
    private var marks: [Marks] = []
    private var assets = NSCache<NSNumber, PHAsset>()
    private var published: Timeline?
    private var revision = 0
    private var lastPublish = DispatchTime(uptimeNanoseconds: 0)
    /// Goes up with every fetch. A scan stops when it no longer matches.
    private var generation = 0
    private var isReloadDue = false
    private var lastLoadSeconds = 0.0
    private var cache = SizeCache()
    private var isCacheRead = false
    private var unsaved = 0
    /// Assets that gave no size this session. Asking again would give the same answer.
    private var unreadable = Set<String>()

    override init() {
        let saved = UserDefaults.standard.data(forKey: Self.arrangementKey)
        arrangement = saved.flatMap { try? JSONDecoder().decode(Arrangement.self, from: $0) } ?? Arrangement()
        wanted = arrangement
        super.init()
        assets.countLimit = 2000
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
        guard access == .notDetermined else { return refreshAccess() }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshAccess() }
        }
    }

    @objc private func refreshAccess() {
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        onStatus?()
        guard access == .authorized || access == .limited, !isObserving else { return }
        isObserving = true
        PHPhotoLibrary.shared().register(self)
        work.async { [weak self] in self?.load() }
    }

    // MARK: Changes the user makes

    func delete(_ items: [MediaItem], in snapshot: Snapshot, completion: @escaping (Outcome) -> Void) {
        perform(completion) {
            PHAssetChangeRequest.deleteAssets(snapshot.assets(for: items) as NSArray)
        }
    }

    func setFavorite(_ isFavorite: Bool, _ asset: PHAsset, completion: @escaping (Outcome) -> Void) {
        perform(completion) {
            PHAssetChangeRequest(for: asset).isFavorite = isFavorite
        }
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
            guard let self = self, let fetch = self.fetch, !self.isReloadDue,
                  changeInstance.changeDetails(for: fetch) != nil else { return }
            self.isReloadDue = true
            // A long iCloud sync reports changes without pause. Waiting in step with the cost of a
            // load keeps the app from spending all its time reloading.
            let wait = max(0.3, self.lastLoadSeconds * 2)
            self.work.asyncAfter(deadline: .now() + wait) { [weak self] in self?.load() }
        }
    }

    private func load() {
        isReloadDue = false
        generation += 1
        let start = DispatchTime.now().uptimeNanoseconds
        if !isCacheRead {
            isCacheRead = true
            if let url = Self.cacheURL, let data = try? Data(contentsOf: url) {
                cache = SizeCache(decoding: data) ?? SizeCache()
            }
        }
        // The newest items are the first screen of a newest-first grid, whatever comes after them.
        if fetch == nil, wanted.sort == .date, !wanted.ascending, (wanted.grouping.axis ?? .date) == .date {
            read(limit: 400)
            if items.contains(where: { wanted.filter.includes($0.kind) }) { publish() }
        }
        read(limit: 0)
        publish()
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized, !items.isEmpty {
            let before = cache.entries.count
            cache.keepOnly(Set(items.map(\.id)))
            unsaved += before - cache.entries.count
        }
        lastLoadSeconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        startScan()
    }

    /// Replaces the fetch result and everything indexed by position in it.
    private func read(limit: Int) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.includeHiddenAssets = false
        options.fetchLimit = limit
        options.wantsIncrementalChangeDetails = false
        let result: PHFetchResult<PHAsset> = PHAsset.fetchAssets(with: options)
        var items: [MediaItem] = []
        var marks: [Marks] = []
        items.reserveCapacity(result.count)
        marks.reserveCapacity(result.count)
        let cache = self.cache
        result.enumerateObjects { (asset: PHAsset, index: Int, _: UnsafeMutablePointer<ObjCBool>) in
            // Ids are compared and hashed a lot. A native string does both much faster than a bridged one.
            var id: String = asset.localIdentifier
            id.makeContiguousUTF8()
            let modified: Date? = asset.modificationDate
            items.append(MediaItem(id: id, position: index, kind: asset.mediaType == .video ? .video : .photo,
                                   created: asset.creationDate, modified: modified, duration: asset.duration,
                                   bytes: cache.bytes(id: id, modified: modified)))
            var mark: Marks = []
            if asset.isFavorite { mark.insert(.favorite) }
            if asset.mediaSubtypes.contains(.photoLive) { mark.insert(.live) }
            marks.append(mark)
        }
        fetch = result
        self.items = items
        self.marks = marks
        assets = NSCache<NSNumber, PHAsset>()
        assets.countLimit = 2000
    }

    /// Always hands over the newest fetch result, even when the grid has nothing to redraw.
    private func publish() {
        guard let fetch = fetch else { return }
        let timeline = Timeline(items: items, arrangement: wanted)
        let isSame = published.map { $0.arrangement == wanted && timeline.looksSame(as: $0) } ?? false
        if !isSame { revision += 1 }
        published = timeline
        lastPublish = .now()
        let snapshot = Snapshot(timeline: timeline, fetch: fetch, revision: revision, marks: marks, ready: assets)
        DispatchQueue.main.async { [weak self] in self?.onSnapshot?(snapshot) }
    }

    private func setStatus(_ change: @escaping (Library) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            change(self)
            self.onStatus?()
        }
    }

    // MARK: Measuring

    private func startScan() {
        let missing = items.indexesToMeasure().filter { !unreadable.contains(items[$0].id) }
        // The first sizes go on screen at once. After that the one second pace applies.
        lastPublish = DispatchTime(uptimeNanoseconds: 0)
        scan(missing[...], generation: generation, showsProgress: missing.count > Self.batchSize)
    }

    /// Measures one batch off `work`, then comes back to record it. A new sort never waits for a scan.
    private func scan(_ queue: ArraySlice<Int>, generation: Int, showsProgress: Bool) {
        guard !queue.isEmpty, let fetch = fetch else { return finishScan(measured: false) }
        if showsProgress {
            let progress = ScanProgress(done: items.count - queue.count, total: items.count)
            setStatus { $0.scanProgress = progress }
        }
        let batch = Array(queue.prefix(Self.batchSize))
        let rest = queue.dropFirst(batch.count)
        DispatchQueue.global(qos: .utility).async { [weak self, work] in
            let sizes = Self.measure(batch, in: fetch)
            work.async { [weak self] in
                guard let self = self, generation == self.generation else { return }
                self.record(batch, sizes)
                // A whole batch without one size, and none ever read, means the system hides them.
                guard !rest.isEmpty, !self.cache.entries.isEmpty else { return self.finishScan(measured: true) }
                let age = DispatchTime.now().uptimeNanoseconds - self.lastPublish.uptimeNanoseconds
                if self.wanted.dependsOnSize, age >= 1_000_000_000 { self.publish() }
                if self.unsaved >= 5000 { self.saveCache() }
                self.scan(rest, generation: generation, showsProgress: showsProgress)
            }
        }
    }

    private static func measure(_ indexes: [Int], in fetch: PHFetchResult<PHAsset>) -> [Int64?] {
        var sizes = [Int64?](repeating: nil, count: indexes.count)
        sizes.withUnsafeMutableBufferPointer { buffer in
            // Each index is written once, by one thread.
            let out = buffer
            DispatchQueue.concurrentPerform(iterations: (indexes.count + chunkSize - 1) / chunkSize) { chunk in
                autoreleasepool {
                    for i in chunk * chunkSize..<min((chunk + 1) * chunkSize, indexes.count) {
                        out[i] = AssetFiles.bytes(of: fetch.object(at: indexes[i]))
                    }
                }
            }
        }
        return sizes
    }

    private func record(_ indexes: [Int], _ sizes: [Int64?]) {
        for (index, size) in zip(indexes, sizes) {
            guard let size = size else {
                unreadable.insert(items[index].id)
                continue
            }
            items[index].bytes = size
            cache.record(id: items[index].id, modified: items[index].modified, bytes: size)
            unsaved += 1
        }
    }

    private func finishScan(measured: Bool) {
        if measured { publish() }
        saveCache()
        let unavailable = cache.entries.isEmpty && !unreadable.isEmpty
        setStatus {
            $0.scanProgress = nil
            $0.sizesUnavailable = unavailable
        }
    }

    // MARK: Size cache file

    private static let cacheURL: URL? = try? FileManager.default
        .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("sizes.heft")

    private func saveCache() {
        guard unsaved > 0, var url = Self.cacheURL else { return }
        do {
            try cache.encoded().write(to: url, options: .atomic)
            // An atomic write makes a new file, so the flag has to be set each time.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            unsaved = 0
        } catch {
            // The next save tries again. Losing the file only costs a rescan.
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
            self?.saveCache()
            DispatchQueue.main.async(execute: end)
        }
    }
}
