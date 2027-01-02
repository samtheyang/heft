import Foundation

/// Opens the Photos app on the day of an item. Photos understands links to a single photo, and iOS uses them itself,
/// but Photos on iOS 18 stays on the library when one comes in. A search is the closest that a link gets there.
enum PhotosLink {
    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter
    }()

    static func url(for item: MediaItem) -> URL? {
        var link = URLComponents()
        link.scheme = "photos-navigation"
        link.host = "search"
        // An item without a date leaves only the library to open.
        if let created = item.created {
            // Photos takes only what comes before a comma, and would leave out the year.
            let words = day.string(from: created).replacingOccurrences(of: ",", with: "")
            link.queryItems = [URLQueryItem(name: "searchTerm", value: words)]
        } else {
            link.host = "library"
        }
        return link.url
    }
}
