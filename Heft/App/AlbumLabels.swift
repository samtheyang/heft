import Foundation

extension Labels {
    static func albums(_ n: Int) -> String { n == 1 ? "1 album" : "\(n.formatted()) albums" }
}

/// What the user is told before something goes from a shared album.
enum SharedWarning {
    static let explanation = "The photos will be deleted for everyone, including you."

    static func question(albums: Int) -> String { "Delete \(albums.formatted()) shared \(albums == 1 ? "album" : "albums")?" }

    static func question(items: Int) -> String { "Delete \(Labels.count(items))?" }
}

/// What the user is told before albums are deleted.
extension AlbumRemoval {
    /// "3 albums · 14 GB", for the toolbar.
    var summary: String { bytes > 0 ? "\(Labels.albums(albums.count)) · \(Labels.bytes(bytes))" : Labels.albums(albums.count) }

    var question: String { "Delete \(Labels.albums(albums.count))?" }

    var explanation: String {
        let isOne = albums.count == 1
        guard !members.isEmpty else { return "\(isOne ? "It has" : "They have") no photos or videos." }
        let (items, them) = members.count == 1 ? ("item", "it") : ("items", "them")
        return "Deleting only the \(isOne ? "album keeps its" : "albums keeps their") photos and videos in your library. "
            + "Deleting the \(items) too removes \(them) from iCloud and every other album."
    }

    var albumsAction: String { "Delete \(Labels.albums(albums.count).capitalized)" }

    var itemsAction: String { "\(albumsAction) and \(Labels.count(members.count).capitalized)" }

    var itemsQuestion: String { "Delete \(Labels.albums(albums.count)) and \(Labels.count(members.count))?" }

    /// Everything that deleting the items reaches.
    var itemsWarning: String {
        let isOne = members.count == 1
        var parts: [String] = []
        if bytes > 0 { parts.append("\(isOne ? "The item takes" : "The items take") up \(Labels.bytes(bytes)).") }
        let them = isOne ? "it" : "them"
        parts.append("Deleting \(them) also removes \(them) from iCloud and from any other album.")
        if sharedCount > 0 {
            let who = isOne ? "It is" : sharedCount == 1 ? "1 of them is" : "\(sharedCount.formatted()) of them are"
            parts.append("\(who) also in \(sharedCount == 1 ? "an album" : "albums") you are keeping.")
        }
        parts.append("\(isOne ? "It stays" : "They stay") in Recently Deleted for 30 days.")
        // Its first question says that the photos will not be deleted, which is true only of that question.
        parts.append("\n\niOS asks twice, first about the \(albums.count == 1 ? "album" : "albums"), then about the \(isOne ? "item" : "items").")
        return parts.joined(separator: " ")
    }
}
