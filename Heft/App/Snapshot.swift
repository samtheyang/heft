import Foundation
import Photos

/// The assets behind one read of the library. An item's position is valid only with the read it came from,
/// so every snapshot carries the assets its items belong to.
final class Assets {
    /// Nil for assets that came from several fetches, as those in shared albums do.
    let fetch: PHFetchResult<PHAsset>?
    private let list: [PHAsset]
    private let ready = NSCache<NSNumber, PHAsset>()

    init(fetch: PHFetchResult<PHAsset>) {
        self.fetch = fetch
        list = []
        ready.countLimit = 2000
    }

    init(list: [PHAsset]) {
        fetch = nil
        self.list = list
    }

    /// May read the Photos database, and keeps nothing.
    func asset(at position: Int) -> PHAsset { fetch?.object(at: position) ?? list[position] }

    /// May read the Photos database. Sorted by size, neighbours in the grid are far apart in the
    /// fetch result, so scrolling uses `readyAsset` and looks the rest up off the main thread.
    func asset(for item: MediaItem) -> PHAsset {
        if let ready = readyAsset(for: item) { return ready }
        let asset = asset(at: item.position)
        ready.setObject(asset, forKey: NSNumber(value: item.position))
        return asset
    }

    /// Reads every missing asset in one trip to the database.
    func assets(for items: [MediaItem]) -> [PHAsset] {
        guard let fetch = fetch else { return items.map { list[$0.position] } }
        let missing = IndexSet(items.filter { readyAsset(for: $0) == nil }.map(\.position))
        guard !missing.isEmpty else { return items.map { asset(for: $0) } }
        // Held here as well, because the cache cannot hold a whole album.
        var found: [Int: PHAsset] = [:]
        for (position, asset) in zip(missing, fetch.objects(at: missing)) {
            found[position] = asset
            ready.setObject(asset, forKey: NSNumber(value: position))
        }
        return items.map { found[$0.position] ?? asset(for: $0) }
    }

    func readyAsset(for item: MediaItem) -> PHAsset? {
        fetch == nil ? list[item.position] : ready.object(forKey: NSNumber(value: item.position))
    }
}

/// What one screen shows at one moment: the library or an album.
struct Snapshot {
    var timeline: Timeline
    let assets: Assets
    /// Changes only when the grid would look different.
    let revision: Int
    /// How many items there are before the filter.
    let itemCount: Int
    /// Nil for the whole library.
    let album: Album?
}

/// Every album at one moment, with the items that their members point into.
struct AlbumsSnapshot {
    let shelf: AlbumShelf
    let sort: AlbumSort
    let items: [MediaItem]
    let assets: Assets
    /// Changes only when the shelf or its sort does.
    let revision: Int
}
