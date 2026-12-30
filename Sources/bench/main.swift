// Times what runs when the user changes the sort, at 100,000 items. Run: swift run -c release -Xswiftc -enable-testing bench
import Foundation
@testable import HeftCore

var rng = SystemRandomNumberGenerator()
let n = 100_000
let now = Date()
let items: [MediaItem] = (0..<n).map { i in
    let isVideo = i % 6 == 0
    let date = now.addingTimeInterval(-Double(i) * 3000)
    return MediaItem(id: UUID().uuidString + "/L0/001", position: i, kind: isVideo ? .video : .photo, category: isVideo ? .video : .photo,
                     created: date, modified: date, duration: isVideo ? .random(in: 1...3000, using: &rng) : 0,
                     bytes: .random(in: 100_000...2_000_000_000, using: &rng))
}

func time(_ name: String, _ work: () -> Int) {
    var runs: [Double] = []
    var check = 0
    for _ in 0..<9 {
        let start = DispatchTime.now().uptimeNanoseconds
        check = work()
        runs.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    runs.sort()
    print(name.padding(toLength: 34, withPad: " ", startingAt: 0),
          String(format: "median %7.3f ms  range %.3f to %.3f  result %d", runs[4], runs[0], runs[8], check))
}

time("sort by size, group by size") { Timeline(items: items, arrangement: .init(sort: .size, grouping: .size)).count }
time("sort by size, group by day") { Timeline(items: items, arrangement: .init(sort: .size, grouping: .day)).sections.count }
time("sort by date, group by month") { Timeline(items: items, arrangement: .init(sort: .date, grouping: .month)).sections.count }
time("sort by length, videos only") { Timeline(items: items, arrangement: .init(sort: .length, grouping: .length, filter: .videos)).count }

time("sort by size, group by category") { Timeline(items: items, arrangement: .init(sort: .size, grouping: .category)).count }
let inAlbums: [[Int32]] = (0..<200).map { a in stride(from: Int32(a), to: Int32(n), by: 100).map { $0 } }
time("total up 200 albums of 1,000") {
    AlbumShelf(albums: inAlbums.enumerated().map { Album(id: "\($0)", title: "Album \($0)", kind: .user, canDelete: true, members: $1, items: items) }, sort: .size).user.count
}

let byDay = Timeline(items: items, arrangement: .init(sort: .size, grouping: .day)).sections.map(\.range.count)
time("lay out the day grid") { Int(GridGeometry(width: 402, columns: 4, style: GridStyle(spacing: 2, lineSpacing: 2), headerHeight: 52, counts: byDay, scale: 3).contentHeight) }
let grid = GridGeometry(width: 402, columns: 4, style: GridStyle(spacing: 2, lineSpacing: 2), headerHeight: 52, counts: byDay, scale: 3)
time("find visible cells, 1000 frames") {
    (0..<1000).reduce(0) { sum, i in
        let y = grid.contentHeight * CGFloat(i) / 1000
        return sum + grid.visible(minY: y, maxY: y + 874).reduce(0) { $0 + $1.rows.count }
    }
}
var cache = SizeCache()
for item in items { cache.record(id: item.id, modified: item.modified, bytes: item.bytes!) }
let file = cache.encoded()
time("read the size cache from disk form") { SizeCache(decoding: file)!.entries.count }
