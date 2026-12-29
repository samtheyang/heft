import Foundation
import ObjectiveC
import Photos

/// The albums that go with one read of the library, and the fetches that tell when they change.
struct AlbumReading {
    /// Collections with nothing to add here. "Recents" is the library itself, and "Recently Added" is the
    /// library by date. Hidden items are not read. Shared albums hold copies that are not in the library, so
    /// they would look empty and worth deleting, and deleting one takes it away from everyone in it.
    private static let skipped: Set<PHAssetCollectionSubtype> = [
        .smartAlbumUserLibrary, .smartAlbumRecentlyAdded, .smartAlbumAllHidden, .albumCloudShared, .albumMyPhotoStream,
    ]

    private let albums: [Album]
    // Photos reports no change at all for a fetch made without incremental change details, so these keep the default.
    private let lists: [PHFetchResult<PHAssetCollection>]
    private let contents: [PHFetchResult<PHAsset>]

    /// Goes through every member of every album.
    init(items: [MediaItem]) {
        var places: [String: Int32] = [:]
        places.reserveCapacity(items.count)
        for (index, item) in items.enumerated() { places[item.id] = Int32(index) }

        var albums: [Album] = []
        var contents: [PHFetchResult<PHAsset>] = []
        func read(_ list: PHFetchResult<PHAssetCollection>, as kind: Album.Kind) {
            list.enumerateObjects { (collection: PHAssetCollection, _: Int, _: UnsafeMutablePointer<ObjCBool>) in
                guard !Self.skipped.contains(collection.assetCollectionSubtype) else { return }
                autoreleasepool {
                    let content: PHFetchResult<PHAsset> = PHAsset.fetchAssets(in: collection, options: nil)
                    contents.append(content)
                    var members: [Int32] = []
                    content.enumerateObjects { (asset: PHAsset, _: Int, _: UnsafeMutablePointer<ObjCBool>) in
                        if let place = places[asset.nativeID] { members.append(place) }
                    }
                    // An empty album of the user's is worth deleting. An empty one from iOS says nothing.
                    guard kind == .user || !members.isEmpty else { return }
                    albums.append(Album(id: collection.nativeID, title: collection.localizedTitle ?? "Untitled album", kind: kind,
                                        canDelete: kind == .user && collection.canPerform(.delete),
                                        members: members, items: items,
                                        holdsOtherItems: members.isEmpty && !Self.isEmpty(collection)))
                }
            }
        }
        let user = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        let automatic = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil)
        read(user, as: .user)
        read(automatic, as: .automatic)
        self.albums = albums
        self.contents = contents
        lists = [user, automatic]
    }

    /// Asks Photos about hidden items too. With the Hidden album locked a fetch leaves those out, and then only
    /// the estimate can give them away.
    static func isEmpty(_ collection: PHAssetCollection) -> Bool {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.fetchLimit = 1
        return PHAsset.fetchAssets(in: collection, options: options).count == 0
            && [0, NSNotFound].contains(collection.estimatedAssetCount)
    }

    func album(id: String) -> Album? { albums.first { $0.id == id } }

    /// The albums with the sizes read so far. `items` are the ones this was made with.
    func shelf(items: [MediaItem], sort: AlbumSort) -> AlbumShelf {
        AlbumShelf(albums: albums.map {
            Album(id: $0.id, title: $0.title, kind: $0.kind, canDelete: $0.canDelete, members: $0.members, items: items,
                  holdsOtherItems: $0.members.isEmpty && !$0.isEmpty)
        }, sort: sort)
    }

    /// True when an album was added, removed or renamed, or holds other items than before.
    func isChanged(by change: PHChange) -> Bool {
        lists.contains { change.changeDetails(for: $0) != nil } || contents.contains { change.changeDetails(for: $0) != nil }
    }
}
