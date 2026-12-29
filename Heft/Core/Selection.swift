import Foundation

/// What the user has picked in one timeline. Kept by asset id, so it can move to the next timeline.
struct Selection {
    let timeline: Timeline
    private(set) var bytes: Int64 = 0
    /// Asset id to flat index.
    private var flats: [String: Int] = [:]
    private var countBySection: [Int]

    var count: Int { flats.count }
    var items: [MediaItem] { flats.values.sorted().map { timeline[$0] } }

    init(_ timeline: Timeline) {
        self.timeline = timeline
        countBySection = [Int](repeating: 0, count: timeline.sections.count)
    }

    /// The same picks in a new timeline. Anything it no longer shows is dropped, so nothing
    /// out of sight can be deleted.
    func moved(to timeline: Timeline) -> Selection {
        var next = Selection(timeline)
        guard !flats.isEmpty else { return next }
        for (section, group) in timeline.sections.enumerated() {
            for flat in group.range where contains(timeline[flat]) { next.insert(flat, section: section) }
        }
        return next
    }

    func contains(_ item: MediaItem) -> Bool { flats[item.id] != nil }

    func holdsAll(ofSection section: Int) -> Bool {
        countBySection[section] == timeline.sections[section].range.count
    }

    mutating func insert(_ flat: Int, section: Int) {
        let item = timeline[flat]
        guard flats.updateValue(flat, forKey: item.id) == nil else { return }
        countBySection[section] += 1
        bytes += item.bytes ?? 0
    }

    mutating func remove(_ flat: Int, section: Int) {
        let item = timeline[flat]
        guard flats.removeValue(forKey: item.id) != nil else { return }
        countBySection[section] -= 1
        bytes -= item.bytes ?? 0
    }

    mutating func toggle(section: Int) {
        let removing = holdsAll(ofSection: section)
        for flat in timeline.sections[section].range {
            if removing { remove(flat, section: section) } else { insert(flat, section: section) }
        }
    }
}
