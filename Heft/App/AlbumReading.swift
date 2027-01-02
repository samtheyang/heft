import Foundation
import ObjectiveC
import Photos

/// Every album of one kind of library and what is in it, as Photos hands it out. Making one is quick, and the
/// fetches tell later when something changes.
struct AlbumContents {
    /// Collections with nothing to add here. "Recents" is the library itself, and "Recently Added" is the
    /// library by date. Hidden items are not read. Shared albums hold copies that are not in the library, so
    /// they have a tab of their own.
    private static let skipped: Set<PHAssetCollectionSubtype> = [
        .smartAlbumUserLibrary, .smartAlbumRecentlyAdded, .smartAlbumAllHidden, .albumCloudShared, .albumMyPhotoStream,
    ]

    fileprivate struct Entry {
        let collection: PHAssetCollection
        let kind: Album.Kind
        let content: PHFetchResult<PHAsset>
    }

    fileprivate private(set) var entries: [Entry] = []
    // Photos reports no change at all for a fetch made without incremental change details, so these keep the default.
    private var lists: [PHFetchResult<PHAssetCollection>] = []

    init(of source: Library.Source) {
        switch source {
        case .device:
            read(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil), as: .user) {
                !Self.skipped.contains($0.assetCollectionSubtype)
            }
            read(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil), as: .automatic) {
                !Self.skipped.contains($0.assetCollectionSubtype)
            }
        case .shared:
            var subtype = PHAssetCollectionSubtype.albumCloudShared
            #if DEBUG
            if TestAlbums.standInForShared { subtype = .any }
            #endif
            read(PHAssetCollection.fetchAssetCollections(with: .album, subtype: subtype, options: nil), as: .user) { _ in true }
        }
    }

    private mutating func read(_ list: PHFetchResult<PHAssetCollection>, as kind: Album.Kind, where isIncluded: (PHAssetCollection) -> Bool) {
        lists.append(list)
        for index in 0..<list.count {
            let collection = list.object(at: index)
            guard isIncluded(collection) else { continue }
            entries.append(Entry(collection: collection, kind: kind, content: PHAsset.fetchAssets(in: collection, options: nil)))
        }
    }

    /// Every photo and video in the albums, once each and the newest first.
    func assets() -> [PHAsset] {
        var known = Set<String>(), assets: [PHAsset] = []
        for entry in entries {
            entry.content.enumerateObjects { (asset: PHAsset, _: Int, _: UnsafeMutablePointer<ObjCBool>) in
                guard asset.mediaType == .image || asset.mediaType == .video, known.insert(asset.nativeID).inserted else { return }
                assets.append(asset)
            }
        }
        return assets.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    /// True when an album was added, removed or renamed, or holds other items than before.
    func isChanged(by change: PHChange) -> Bool {
        lists.contains { change.changeDetails(for: $0) != nil } || entries.contains { change.changeDetails(for: $0.content) != nil }
    }
}

/// The albums that go with one read of the library.
struct AlbumReading {
    private var albums: [Album] = []
    private let contents: AlbumContents
    /// The id of the album that iOS keeps the favorites in.
    private var favoritesID: String?

    /// Goes through every member of every album.
    init(_ contents: AlbumContents, items: [MediaItem]) {
        self.contents = contents
        var places: [String: Int32] = [:]
        places.reserveCapacity(items.count)
        for (index, item) in items.enumerated() { places[item.id] = Int32(index) }
        for entry in contents.entries {
            autoreleasepool {
                var members: [Int32] = []
                entry.content.enumerateObjects { (asset: PHAsset, _: Int, _: UnsafeMutablePointer<ObjCBool>) in
                    if let place = places[asset.nativeID] { members.append(place) }
                }
                let collection = entry.collection
                if collection.assetCollectionSubtype == .smartAlbumFavorites { favoritesID = collection.nativeID }
                // An empty album of the user's is worth deleting. An empty one from iOS says nothing.
                guard entry.kind == .user || !members.isEmpty else { return }
                albums.append(Album(id: collection.nativeID, title: collection.localizedTitle ?? "Untitled album", kind: entry.kind,
                                    edits: entry.kind == .user ? Album.Edits(of: collection) : [], members: members, items: items))
            }
        }
    }

    func album(id: String) -> Album? { albums.first { $0.id == id } }

    /// The albums with the sizes read so far. `items` are the ones this was made with.
    func shelf(items: [MediaItem], sort: AlbumSort) -> AlbumShelf {
        AlbumShelf(albums: albums.map { $0.holding($0.members, of: items) }, sort: sort)
    }

    /// Shows a change before Photos has made it. The next reading says what came of it.
    mutating func change(_ id: String, adding: Set<Int32> = [], removing: Set<Int32> = [], items: [MediaItem]) {
        guard let index = albums.firstIndex(where: { $0.id == id }) else { return }
        albums[index] = albums[index].holding(Set(albums[index].members).union(adding).subtracting(removing).sorted(), of: items)
    }

    mutating func changeFavorites(adding: Set<Int32>, removing: Set<Int32>, items: [MediaItem]) {
        if let id = favoritesID { change(id, adding: adding, removing: removing, items: items) }
    }

    func isChanged(by change: PHChange) -> Bool { contents.isChanged(by: change) }
}

private extension Album.Edits {
    init(of collection: PHAssetCollection) {
        self = []
        #if DEBUG
        if TestAlbums.standInForShared, collection.localizedTitle == TestAlbums.locked { return }
        #endif
        if collection.canPerform(.delete) { insert(.delete) }
        if collection.canPerform(.addContent) { insert(.add) }
        // In a shared album iOS can allow the second and not the first.
        if collection.canPerform(.removeContent) || collection.canPerform(.deleteContent) { insert(.remove) }
    }
}
