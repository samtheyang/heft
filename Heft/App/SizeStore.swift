import Foundation

/// The size cache and the file it lives in. Used on one queue.
final class SizeStore {
    private static let saveInterval: UInt64 = 3_000_000_000
    private let url: URL?

    private var cache = SizeCache()
    private var isLoaded = false
    private var isChanged = false
    private var lastSave: UInt64 = 0

    init(_ name: String) {
        url = try? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(name)
    }

    /// Reads the file the first time.
    func load() {
        guard !isLoaded else { return }
        isLoaded = true
        if let url = url, let data = try? Data(contentsOf: url) { cache = SizeCache(decoding: data) ?? SizeCache() }
    }

    func lookUp(id: String, modified: Date?) -> (bytes: Int64?, reading: SizeReading) {
        cache.lookUp(id: id, modified: modified)
    }

    func record(id: String, modified: Date?, bytes: Int64?) {
        let old = cache.entries[id]
        cache.record(id: id, modified: modified, bytes: bytes)
        if cache.entries[id] != old { isChanged = true }
    }

    func keepOnly(_ ids: Set<String>) {
        let count = cache.entries.count
        cache.keepOnly(ids)
        if cache.entries.count != count { isChanged = true }
    }

    /// Call often during a scan. Closing the app then loses a few seconds of reading at most.
    func saveIfDue() {
        if DispatchTime.now().uptimeNanoseconds - lastSave >= Self.saveInterval { save() }
    }

    func save() {
        guard isChanged, var url = url else { return }
        lastSave = DispatchTime.now().uptimeNanoseconds
        do {
            try cache.encoded().write(to: url, options: .atomic)
            // An atomic write makes a new file, so the flag has to be set each time.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            isChanged = false
        } catch {
            // The next save tries again. Losing the file only costs a rescan.
        }
    }
}
