import Foundation
import Photos

/// Facts about an asset that the grid draws but never sorts by.
struct Marks: OptionSet {
    let rawValue: UInt8
    static let favorite = Marks(rawValue: 1)
    static let live = Marks(rawValue: 2)
}

/// The assets behind one read of the library. An item's position is valid only with the read it came from,
/// so every snapshot carries the assets its items belong to.
final class Assets {
    let fetch: PHFetchResult<PHAsset>
    private let marks: [Marks]
    private let ready = NSCache<NSNumber, PHAsset>()

    init(fetch: PHFetchResult<PHAsset>, marks: [Marks]) {
        self.fetch = fetch
        self.marks = marks
        ready.countLimit = 2000
    }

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
        guard !missing.isEmpty else { return items.map { asset(for: $0) } }
        // Held here as well, because the cache cannot hold a whole album.
        var found: [Int: PHAsset] = [:]
        for (position, asset) in zip(missing, fetch.objects(at: missing)) {
            found[position] = asset
            ready.setObject(asset, forKey: NSNumber(value: position))
        }
        return items.map { found[$0.position] ?? asset(for: $0) }
    }

    func readyAsset(for item: MediaItem) -> PHAsset? { ready.object(forKey: NSNumber(value: item.position)) }

    func marks(for item: MediaItem) -> Marks { marks[item.position] }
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
    let albumTitle: String?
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
