import Foundation

/// File sizes read so far, kept on disk so a launch never re-reads an unchanged library.
struct SizeCache {
    struct Entry: Equatable {
        /// The asset's modification time when the size was read. An edit makes the entry stale.
        let modified: Double
        let bytes: Int64
    }

    private(set) var entries: [String: Entry] = [:]

    func bytes(id: String, modified: Date?) -> Int64? {
        guard let entry = entries[id], entry.modified == Self.stamp(modified) else { return nil }
        return entry.bytes
    }

    mutating func record(id: String, modified: Date?, bytes: Int64) {
        entries[id] = Entry(modified: Self.stamp(modified), bytes: bytes)
    }

    /// Drops entries for assets that are gone.
    mutating func keepOnly(_ ids: Set<String>) {
        entries = entries.filter { ids.contains($0.key) }
    }

    private static func stamp(_ date: Date?) -> Double { date?.timeIntervalSinceReferenceDate ?? 0 }

    // MARK: File format: magic, then (id length UInt8, id UTF-8, modified Double, bytes Int64) per entry.

    private static let magic: [UInt8] = Array("HEFT1".utf8)

    func encoded() -> Data {
        var out: [UInt8] = Self.magic
        out.reserveCapacity(entries.count * 58 + Self.magic.count)
        for (id, entry) in entries {
            let utf8 = Array(id.utf8)
            guard utf8.count <= Int(UInt8.max) else { continue }
            out.append(UInt8(utf8.count))
            out.append(contentsOf: utf8)
            withUnsafeBytes(of: entry.modified.bitPattern.littleEndian) { out.append(contentsOf: $0) }
            withUnsafeBytes(of: entry.bytes.littleEndian) { out.append(contentsOf: $0) }
        }
        return Data(out)
    }

    init() {}

    /// Returns nil for a file that is not a cache or is cut short. The caller starts over.
    init?(decoding data: Data) {
        let input = [UInt8](data)
        guard input.starts(with: Self.magic) else { return nil }
        var at = Self.magic.count
        entries.reserveCapacity(input.count / 58)

        func word(_ offset: Int) -> UInt64 {
            var value: UInt64 = 0
            for i in 0..<8 { value |= UInt64(input[offset + i]) << (8 * UInt64(i)) }
            return value
        }
        while at < input.count {
            let length = Int(input[at])
            let next = at + 1 + length + 16
            guard next <= input.count else { return nil }
            let id = String(decoding: input[(at + 1)..<(at + 1 + length)], as: UTF8.self)
            entries[id] = Entry(modified: Double(bitPattern: word(at + 1 + length)),
                                bytes: Int64(bitPattern: word(at + 9 + length)))
            at = next
        }
    }
}

extension Array where Element == MediaItem {
    /// Indexes still missing a size, longest videos first. The biggest files are nearly always long
    /// videos, so the top of a largest-first grid settles within the first moments of a scan.
    func indexesToMeasure() -> [Int] {
        let missing = indices.filter { self[$0].bytes == nil }
        let videos = missing.filter { self[$0].kind == .video }.sorted { self[$0].duration > self[$1].duration }
        return videos + missing.filter { self[$0].kind == .photo }
    }
}
