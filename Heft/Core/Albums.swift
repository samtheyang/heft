import Foundation

/// An album, or one of the collections iOS fills by itself, over one set of items.
struct Album: Equatable {
    enum Kind: Equatable {
        case user, automatic
    }

    /// What iOS lets the user do with an album.
    struct Edits: OptionSet {
        let rawValue: UInt8
        static let delete = Edits(rawValue: 1)
        static let add = Edits(rawValue: 2)
        static let remove = Edits(rawValue: 4)
        static let all: Edits = [.delete, .add, .remove]
    }

    /// `PHAssetCollection.localIdentifier`.
    let id: String
    let title: String
    let kind: Kind
    let edits: Edits
    /// Ascending indexes into the items the shelf was made with.
    let members: [Int32]
    let bytes: Int64
    /// Index of the newest member, for the cover.
    let cover: Int32?
    let newest: Date?

    var canDelete: Bool { edits.contains(.delete) }

    init(id: String, title: String, kind: Kind, edits: Edits, members: [Int32], items: [MediaItem]) {
        self.id = id
        self.title = title
        self.kind = kind
        self.edits = edits
        self.members = members.sorted()
        bytes = members.reduce(0) { $0 + (items[Int($1)].bytes ?? 0) }
        cover = members.max { (items[Int($0)].created ?? .distantPast) < (items[Int($1)].created ?? .distantPast) }
        newest = cover.flatMap { items[Int($0)].created }
    }

    /// The album over the same items with other ones in it.
    func holding(_ members: [Int32], of items: [MediaItem]) -> Album {
        Album(id: id, title: title, kind: kind, edits: edits, members: members, items: items)
    }
}

enum AlbumSort: String, CaseIterable {
    case size, count, newest, name
}

/// Every album, in display order.
struct AlbumShelf: Equatable {
    static let empty = AlbumShelf(albums: [], sort: .size)

    let user: [Album]
    let automatic: [Album]

    init(albums: [Album], sort: AlbumSort) {
        func byName(_ a: Album, _ b: Album) -> Bool {
            let order = a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
        let sorted = albums.sorted { a, b in
            switch sort {
            case .size where a.bytes != b.bytes: return a.bytes > b.bytes
            case .count where a.members.count != b.members.count: return a.members.count > b.members.count
            case .newest where a.newest != b.newest: return (a.newest ?? .distantPast) > (b.newest ?? .distantPast)
            default: return byName(a, b)
            }
        }
        user = sorted.filter { $0.kind == .user }
        automatic = sorted.filter { $0.kind == .automatic }
    }

    /// The user's albums with nothing in them. iOS keeps hidden photos from apps, so an album that holds only
    /// those looks the same. Deleting it leaves the photos hidden in the library, like any album deletion.
    var emptyAlbums: [Album] { user.filter { $0.canDelete && $0.members.isEmpty } }

    func album(id: String) -> Album? { user.first { $0.id == id } ?? automatic.first { $0.id == id } }
}

/// What deleting some albums would do. An item in two picked albums is counted, and deleted, once.
struct AlbumRemoval: Equatable {
    let albums: [Album]
    /// Ascending indexes of every item in the picked albums.
    let members: [Int32]
    let bytes: Int64
    /// How many of those items are also in an album that was not picked.
    let sharedCount: Int

    /// Ids that are not deletable albums on the shelf are ignored.
    init(ids: Set<String>, shelf: AlbumShelf, items: [MediaItem]) {
        albums = shelf.user.filter { $0.canDelete && ids.contains($0.id) }
        let removed = Set(albums.map(\.id))
        let inside = Set(albums.flatMap(\.members))
        let outside = Set(shelf.user.filter { !removed.contains($0.id) }.flatMap(\.members))
        members = inside.sorted()
        bytes = members.reduce(0) { $0 + (items[Int($1)].bytes ?? 0) }
        sharedCount = inside.intersection(outside).count
    }
}
