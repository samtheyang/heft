import Foundation

/// What a section of the grid holds. Titles are made from this on demand, because a
/// day-grouped library can have thousands of sections and only a few are ever on screen.
enum GroupKey: Hashable {
    case everything
    case day(Date), month(Date), year(Date), undated
    case size(SizeBucket), unmeasured
    case length(LengthBucket), photos
}

/// The library in display order. Immutable, so it can be built off the main thread and handed over.
struct Timeline {
    struct Section: Equatable {
        let key: GroupKey
        /// Range of flat indexes into the timeline.
        let range: Range<Int>
        let bytes: Int64
    }

    static let empty = Timeline(items: [], arrangement: Arrangement())

    let arrangement: Arrangement
    let sections: [Section]
    let totalBytes: Int64
    private let items: [MediaItem]
    private let order: [Int32]

    var count: Int { order.count }

    /// The item at a flat index, counting across sections.
    subscript(flat: Int) -> MediaItem { items[Int(order[flat])] }

    func item(section: Int, row: Int) -> MediaItem { self[sections[section].range.lowerBound + row] }

    func flatIndex(section: Int, row: Int) -> Int { sections[section].range.lowerBound + row }

    func location(flat: Int) -> (section: Int, row: Int) {
        var low = 0, high = sections.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if sections[middle].range.lowerBound <= flat { low = middle } else { high = middle - 1 }
        }
        return (low, flat - sections[low].range.lowerBound)
    }

    func flatIndex(ofID id: String) -> Int? {
        order.firstIndex { items[Int($0)].id == id }
    }

    /// True when the two would look the same on screen, so a reload can be skipped.
    func looksSame(as other: Timeline) -> Bool {
        count == other.count && sections == other.sections
            && zip(order, other.order).allSatisfy { items[Int($0)] == other.items[Int($1)] }
    }

    /// Sorts and groups. `items` should arrive in date order, which keeps calendar work to one
    /// lookup per day instead of one per item. Any order gives the same result.
    init(items: [MediaItem], arrangement: Arrangement, calendar: Calendar = .current) {
        struct Row {
            let group: Int64
            let sort: Int64
            let index: Int32
        }

        // Everything sorts ascending on these keys. Descending negates them, and a missing
        // value is `last` in both directions so unknowns never lead the grid.
        let last = Int64.max
        let sortSign: Int64 = arrangement.ascending ? 1 : -1
        let groupSign = arrangement.grouping.axis == arrangement.sort ? sortSign : -1

        var grouper = Grouper(grouping: arrangement.grouping, calendar: calendar)
        var rows: [Row] = []
        rows.reserveCapacity(items.count)
        for (index, item) in items.enumerated() where arrangement.filter.includes(item.kind) {
            let sortValue: Int64?
            switch arrangement.sort {
            case .size: sortValue = item.bytes
            case .date: sortValue = item.created.map { Int64($0.timeIntervalSinceReferenceDate * 1000) }
            case .length: sortValue = item.kind == .video ? Int64(item.duration * 1000) : nil
            }
            rows.append(Row(group: grouper.rank(item).map { $0 * groupSign } ?? last,
                            sort: sortValue.map { $0 * sortSign } ?? last,
                            index: Int32(index)))
        }
        rows.sort { a, b in
            if a.group != b.group { return a.group < b.group }
            if a.sort != b.sort { return a.sort < b.sort }
            return a.index < b.index
        }

        var sections: [Section] = []
        var total: Int64 = 0
        var start = 0
        while start < rows.count {
            var end = start
            var bytes: Int64 = 0
            while end < rows.count, rows[end].group == rows[start].group {
                bytes += items[Int(rows[end].index)].bytes ?? 0
                end += 1
            }
            sections.append(Section(key: grouper.key(items[Int(rows[start].index)]), range: start..<end, bytes: bytes))
            total += bytes
            start = end
        }

        self.items = items
        self.arrangement = arrangement
        self.sections = sections
        self.totalBytes = total
        self.order = rows.map(\.index)
    }
}

/// Maps an item to its group: a rank to order by, and a key to title it with.
private struct Grouper {
    let grouping: Arrangement.Grouping
    let calendar: Calendar
    private var span = DateInterval(start: .distantPast, duration: 0)

    init(grouping: Arrangement.Grouping, calendar: Calendar) {
        self.grouping = grouping
        self.calendar = calendar
    }

    mutating func rank(_ item: MediaItem) -> Int64? {
        switch grouping {
        case .none: return 0
        case .day: return startOf(.day, item)
        case .month: return startOf(.month, item)
        case .year: return startOf(.year, item)
        case .size: return item.bytes.map { Int64(SizeBucket(bytes: $0).rawValue) }
        case .length: return item.kind == .video ? Int64(LengthBucket(seconds: item.duration).rawValue) : nil
        }
    }

    mutating func key(_ item: MediaItem) -> GroupKey {
        switch grouping {
        case .none: return .everything
        case .day: return startOf(.day, item) == nil ? .undated : .day(span.start)
        case .month: return startOf(.month, item) == nil ? .undated : .month(span.start)
        case .year: return startOf(.year, item) == nil ? .undated : .year(span.start)
        case .size: return item.bytes.map { .size(SizeBucket(bytes: $0)) } ?? .unmeasured
        case .length: return item.kind == .video ? .length(LengthBucket(seconds: item.duration)) : .photos
        }
    }

    /// Leaves `span` on the calendar unit that holds the item, and reuses it while items stay inside.
    private mutating func startOf(_ unit: Calendar.Component, _ item: MediaItem) -> Int64? {
        guard let date = item.created else { return nil }
        if !(date >= span.start && date < span.end) {
            span = calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 0)
        }
        return Int64(span.start.timeIntervalSinceReferenceDate)
    }
}
