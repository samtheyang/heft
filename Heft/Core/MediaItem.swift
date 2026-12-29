import Foundation

enum MediaKind: UInt8 {
    case photo, video
}

/// How far the size of an item can be trusted.
enum SizeReading: UInt8 {
    /// Never read. The user is waiting for this one.
    case never
    /// Read before, but worth another look. The old answer stands until then, and the user need not know.
    case outdated
    case current
}

/// One photo or video, reduced to what sorting and grouping need.
struct MediaItem: Equatable {
    /// `PHAsset.localIdentifier`.
    let id: String
    /// Index into the fetch result this item was read from. Valid only with that fetch result.
    let position: Int
    let kind: MediaKind
    let category: MediaCategory
    let created: Date?
    let modified: Date?
    /// Seconds. Zero for photos.
    let duration: Double
    /// Bytes across all of the asset's files. Nil until read, or when Photos does not give a size.
    var bytes: Int64?
    var reading = SizeReading.never
    var isFavorite = false
    var isLive = false
}
