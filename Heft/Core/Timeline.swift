import Foundation

/// What a section of the grid holds. Titles are made from this on demand, because a
/// day-grouped library can have thousands of sections and only a few are ever on screen.
enum GroupKey: Hashable {
    case everything
    case day(Date), month(Date), year(Date), undated
    case size(SizeBucket), unmeasured
    case length(LengthBucket), photos
    case category(MediaCategory)

    /// A stable name, for remembering which groups are hidden.
    var name: String {
        switch self {
        case .everything: return "everything"
        case .day(let date): return "day \(Int(date.timeIntervalSinceReferenceDate))"
        case .month(let date): return "month \(Int(date.timeIntervalSinceReferenceDate))"
        case .year(let date): return "year \(Int(date.timeIntervalSinceReferenceDate))"
        case .undated: return "undated"
        case .size(let bucket): return "size \(bucket.rawValue)"
        case .unmeasured: return "unmeasured"
        case .length(let bucket): return "length \(bucket.rawValue)"
        case .photos: return "photos"
        case .category(let category): return "category \(category.rawValue)"
        }
    }
}

/// The library in display order. Immutable, so it can be built off the main thread and handed over.
struct Timeline {
    struct Section: Equatable {
        let key: GroupKey
        /// Range of flat indexes into the timeline.
        let range: Range<Int>
        let bytes: Int64
        /// The user hid this group's items. Its header, count and total stay.
        fileprivate(set) var isHidden = false

        /// How many of its items the grid shows.
        var shownCount: Int { isHidden ? 0 : range.count }
    }

    static let empty = Timeline(items: [], arrangement: Arrangement())

    let arrangement: Arrangement
    private(set) var sections: [Section]
    let totalBytes: Int64
    private var items: [MediaItem]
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

    /// The same timeline with only these groups hidden. Costs one step per group.
    func hiding(_ names: Set<String>) -> Timeline {
        var next = self
        for index in sections.indices {
            next.sections[index].isHidden = sections[index].key != .everything && names.contains(sections[index].key.name)
        }
        return next
    }

    /// The same timeline with other hearts. Nothing moves, even where only favorites are shown.
    func setting(isFavorite: Bool, for ids: Set<String>) -> Timeline {
        var next = self
        for index in items.indices where items[index].isFavorite != isFavorite && ids.contains(items[index].id) {
            next.items[index].isFavorite = isFavorite
        }
        return next
    }

    /// The nearest shown item before or after a flat index. `step` is 1 or -1.
    func shownIndex(from flat: Int, step: Int) -> Int? {
        var next = flat + step
        while next >= 0, next < count {
            let section = sections[location(flat: next).section]
            if !section.isHidden { return next }
            next = step > 0 ? section.range.upperBound : section.range.lowerBound - 1
        }
        return nil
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
    /// `members` limits the timeline to those indexes, for an album. Nil means everything.
    init(items: [MediaItem], members: [Int32]? = nil, arrangement: Arrangement, calendar: Calendar = .current) {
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

        let source: [Int32] = (members ?? Array(0..<Int32(items.count)))
            .filter { arrangement.includes(items[Int($0)]) }

        var grouper = Grouper(grouping: arrangement.grouping, calendar: calendar)
        if arrangement.grouping == .category {
            grouper.orderCategories(source.lazy.map { items[Int($0)] }, smallestFirst: arrangement.sort == .size && arrangement.ascending)
        }
        var rows: [Row] = []
        rows.reserveCapacity(source.count)
        for index in source {
            let item = items[Int(index)]
            let sortValue: Int64?
            switch arrangement.sort {
            case .size: sortValue = item.bytes
            case .date: sortValue = item.created.map { Int64($0.timeIntervalSinceReferenceDate * 1000) }
            case .length: sortValue = item.kind == .video ? Int64(item.duration * 1000) : nil
            }
            rows.append(Row(group: grouper.rank(item).map { $0 * groupSign } ?? last,
                            sort: sortValue.map { $0 * sortSign } ?? last,
                            index: index))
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
    /// Place of each category, by raw value.
    private var categoryRanks = [Int64](repeating: 0, count: MediaCategory.allCases.count)

    init(grouping: Arrangement.Grouping, calendar: Calendar) {
        self.grouping = grouping
        self.calendar = calendar
    }

    /// Categories have no order of their own, so they go by how much space each one takes.
    /// Ranks count down, because groups without an axis are shown highest rank first.
    mutating func orderCategories<Items: Sequence>(_ items: Items, smallestFirst: Bool) where Items.Element == MediaItem {
        var totals = [Int64](repeating: 0, count: MediaCategory.allCases.count)
        for item in items { totals[Int(item.category.rawValue)] += item.bytes ?? 0 }
        let order = totals.indices.sorted {
            totals[$0] == totals[$1] ? $0 < $1 : (totals[$0] > totals[$1]) != smallestFirst
        }
        for (place, category) in order.enumerated() { categoryRanks[category] = Int64(order.count - place) }
    }

    mutating func rank(_ item: MediaItem) -> Int64? {
        switch grouping {
        case .none: return 0
        case .day: return startOf(.day, item)
        case .month: return startOf(.month, item)
        case .year: return startOf(.year, item)
        case .size: return item.bytes.map { Int64(SizeBucket(bytes: $0).rawValue) }
        case .length: return item.kind == .video ? Int64(LengthBucket(seconds: item.duration).rawValue) : nil
        case .category: return categoryRanks[Int(item.category.rawValue)]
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
        case .category: return .category(item.category)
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
