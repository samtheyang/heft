import Foundation

enum MediaKind: UInt8 {
    case photo, video
}

/// One photo or video, reduced to what sorting and grouping need.
struct MediaItem: Equatable {
    /// `PHAsset.localIdentifier`.
    let id: String
    /// Index into the fetch result this item was read from. Valid only with that fetch result.
    let position: Int
    let kind: MediaKind
    let created: Date?
    let modified: Date?
    /// Seconds. Zero for photos.
    let duration: Double
    /// Bytes across all of the asset's files. `nil` until the size indexer has read it.
    var bytes: Int64?
}
