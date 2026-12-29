import Foundation

/// Display text. Formatters are costly to make, so one of each is kept.
/// DateFormatter is safe to use from any thread, but call this from the main thread to stay simple.
enum Labels {
    static func bytes(_ count: Int64) -> String { byteFormatter.string(fromByteCount: count) }

    /// "0:07", "12:30", "1:02:03".
    static func length(_ seconds: Double) -> String {
        let total = seconds.isFinite ? Int(seconds.rounded()) : 0
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }

    static func title(_ key: GroupKey) -> String {
        switch key {
        case .everything: return "Everything"
        case .day(let date): return dayFormatter.string(from: date)
        case .month(let date): return monthFormatter.string(from: date)
        case .year(let date): return yearFormatter.string(from: date)
        case .undated: return "No date"
        case .size(let bucket): return bucket.title
        case .unmeasured: return "Size not read yet"
        case .length(let bucket): return bucket.title
        case .photos: return "Photos"
        case .category(let category): return category.title
        }
    }

    static func count(_ n: Int) -> String {
        let number = countFormatter.string(from: NSNumber(value: n)) ?? "\(n)"
        return n == 1 ? "1 item" : "\(number) items"
    }

    /// The scrubber's bubble: where in the current sort this item sits.
    static func position(_ item: MediaItem, sort: Arrangement.Sort) -> String {
        switch sort {
        case .size: return item.bytes.map(bytes) ?? "Not read yet"
        case .date: return item.created.map(shortMonthFormatter.string(from:)) ?? "No date"
        case .length: return item.kind == .video ? length(item.duration) : "Photos"
        }
    }

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()
    private static let countFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()
    private static let dayFormatter = template("EEEdMMMyyyy")
    private static let monthFormatter = template("MMMMyyyy")
    private static let shortMonthFormatter = template("MMMyyyy")
    private static let yearFormatter = template("yyyy")

    private static func template(_ t: String) -> DateFormatter {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(t)
        return f
    }
}
