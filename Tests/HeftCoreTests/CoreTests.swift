import XCTest
#if XCODE_TESTS
@testable import Heft
#else
@testable import HeftCore
#endif

final class CoreTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func photo(_ id: String, _ date: Date?, _ mb: Double?, _ category: MediaCategory = .photo) -> MediaItem {
        MediaItem(id: id, position: 0, kind: .photo, category: category, created: date, modified: date, duration: 0,
                  bytes: mb.map { Int64($0 * 1_000_000) })
    }

    private func video(_ id: String, _ date: Date?, _ mb: Double?, _ seconds: Double) -> MediaItem {
        MediaItem(id: id, position: 0, kind: .video, category: .video, created: date, modified: date, duration: seconds,
                  bytes: mb.map { Int64($0 * 1_000_000) })
    }

    private lazy var library = [
        photo("beach", day(2026, 7, 4, 23), 4),
        video("wedding", day(2026, 7, 4, 1), 1500, 2400),
        photo("scan", day(2026, 6, 30), nil),
        video("clip", day(2025, 12, 31), 12, 8),
        photo("old", nil, 0.5),
    ]

    private func ids(_ sort: Arrangement.Sort, ascending: Bool = false,
                     _ grouping: Arrangement.Grouping = .none, _ filter: Arrangement.Filter = .all) -> [[String]] {
        let t = Timeline(items: library, arrangement: .init(sort: sort, ascending: ascending, grouping: grouping, filter: filter),
                         calendar: calendar)
        return t.sections.map { s in s.range.map { t[$0].id } }
    }

    func testSortsEachWayWithUnknownsAlwaysLast() {
        XCTAssertEqual(ids(.size), [["wedding", "clip", "beach", "old", "scan"]])
        XCTAssertEqual(ids(.size, ascending: true), [["old", "beach", "clip", "wedding", "scan"]])
        XCTAssertEqual(ids(.date), [["beach", "wedding", "scan", "clip", "old"]])
        XCTAssertEqual(ids(.date, ascending: true), [["clip", "scan", "wedding", "beach", "old"]])
        XCTAssertEqual(ids(.length), [["wedding", "clip", "beach", "scan", "old"]])
        XCTAssertEqual(ids(.length, ascending: true), [["clip", "wedding", "beach", "scan", "old"]])
    }

    func testFilterKeepsOnlyThatKind() {
        XCTAssertEqual(ids(.size, .none, .videos), [["wedding", "clip"]])
        XCTAssertEqual(ids(.size, .none, .photos), [["beach", "old", "scan"]])
    }

    func testGroupsByCalendarUnitInLocalTime() {
        XCTAssertEqual(ids(.size, .day), [["wedding", "beach"], ["scan"], ["clip"], ["old"]])
        XCTAssertEqual(ids(.size, .year), [["wedding", "beach", "scan"], ["clip"], ["old"]])
        XCTAssertEqual(ids(.date, ascending: true, .month), [["clip"], ["scan"], ["wedding", "beach"], ["old"]])
    }

    func testGroupsBySizeAndLengthWithTotals() {
        let t = Timeline(items: library, arrangement: .init(sort: .size, grouping: .size), calendar: calendar)
        XCTAssertEqual(t.sections.map(\.key), [.size(.over1GB), .size(.mb10to50), .size(.mb1to5), .size(.under1MB), .unmeasured])
        XCTAssertEqual(t.sections.map(\.bytes), [1_500_000_000, 12_000_000, 4_000_000, 500_000, 0])
        XCTAssertEqual(t.totalBytes, 1_516_500_000)
        XCTAssertEqual(ids(.size, .length), [["wedding"], ["clip"], ["beach", "old", "scan"]])
    }

    func testResultDoesNotDependOnInputOrder() {
        let arrangement = Arrangement(sort: .size, grouping: .day)
        let a = Timeline(items: library, arrangement: arrangement, calendar: calendar)
        let b = Timeline(items: library.reversed(), arrangement: arrangement, calendar: calendar)
        XCTAssertEqual((0..<a.count).map { a[$0].id }, (0..<b.count).map { b[$0].id })
    }

    func testBucketEdges() {
        XCTAssertEqual(SizeBucket(bytes: 999_999), .under1MB)
        XCTAssertEqual(SizeBucket(bytes: 1_000_000), .mb1to5)
        XCTAssertEqual(SizeBucket(bytes: 1_000_000_000), .over1GB)
        XCTAssertEqual(LengthBucket(seconds: 9.9), .under10s)
        XCTAssertEqual(LengthBucket(seconds: 60), .m1to5)
        XCTAssertEqual(LengthBucket(seconds: 7200), .over30m)
    }

    func testFlatIndexRoundTrip() {
        let t = Timeline(items: library, arrangement: .init(sort: .size, grouping: .day), calendar: calendar)
        for flat in 0..<t.count {
            let at = t.location(flat: flat)
            XCTAssertEqual(t.flatIndex(section: at.section, row: at.row), flat)
            XCTAssertEqual(t.item(section: at.section, row: at.row).id, t[flat].id)
            XCTAssertEqual(t.flatIndex(ofID: t[flat].id), flat)
        }
        XCTAssertNil(t.flatIndex(ofID: "missing"))
    }

    func testLooksSameNoticesASizeChange() {
        let a = Timeline(items: library, arrangement: .init(), calendar: calendar)
        XCTAssertTrue(a.looksSame(as: Timeline(items: library, arrangement: .init(), calendar: calendar)))
        library[2].bytes = 3_000_000
        XCTAssertFalse(a.looksSame(as: Timeline(items: library, arrangement: .init(), calendar: calendar)))
    }

    func testReadsMissingSizesLongestVideosFirstAndOutdatedOnesLast() {
        var items = [photo("a", nil, nil), video("short", nil, nil, 5), video("known", nil, 9, 500), video("long", nil, nil, 90), photo("edited", nil, 3)]
        items[2].reading = .current
        items[4].reading = .outdated
        XCTAssertEqual(items.indexesToMeasure().missing.map { items[$0].id }, ["long", "short", "a"])
        XCTAssertEqual(items.indexesToMeasure().outdated.map { items[$0].id }, ["edited"])
    }

    func testSizesSurviveARelaunch() throws {
        let id = "9F983DBA-EC35-42B8-8773-B597CF782EDD/L0/001"
        var cache = SizeCache()
        cache.record(id: id, modified: day(2026, 1, 1), bytes: 5_000_000_000)
        cache.record(id: "no size", modified: nil, bytes: nil)
        cache.record(id: "gone", modified: nil, bytes: 7)
        cache.keepOnly([id, "no size"])
        let read = try XCTUnwrap(SizeCache(decoding: cache.encoded()))

        XCTAssertEqual(read.lookUp(id: id, modified: day(2026, 1, 1)).bytes, 5_000_000_000)
        XCTAssertEqual(read.lookUp(id: id, modified: day(2026, 1, 1)).reading, .current)
        // Photos gave no size last time. It is asked again, but not as something the user waits for.
        XCTAssertNil(read.lookUp(id: "no size", modified: nil).bytes)
        XCTAssertEqual(read.lookUp(id: "no size", modified: nil).reading, .outdated)
        XCTAssertEqual(read.lookUp(id: "gone", modified: nil).reading, .never)
    }

    func testAChangedItemKeepsItsSizeUntilItIsReadAgain() {
        var cache = SizeCache()
        cache.record(id: "x", modified: day(2026, 1, 1), bytes: 40)
        XCTAssertEqual(cache.lookUp(id: "x", modified: day(2026, 1, 2)).bytes, 40)
        XCTAssertEqual(cache.lookUp(id: "x", modified: day(2026, 1, 2)).reading, .outdated)
        cache.record(id: "x", modified: day(2026, 1, 2), bytes: 50)
        XCTAssertEqual(cache.lookUp(id: "x", modified: day(2026, 1, 2)).bytes, 50)
        XCTAssertEqual(cache.lookUp(id: "x", modified: day(2026, 1, 2)).reading, .current)
    }

    func testSizeCacheRejectsDamagedFiles() {
        var cache = SizeCache()
        cache.record(id: "x", modified: nil, bytes: 1)
        XCTAssertNil(SizeCache(decoding: cache.encoded().dropLast()))
        XCTAssertNil(SizeCache(decoding: Data("nope".utf8)))
        XCTAssertNil(SizeCache(decoding: Data()))
    }

    func testCategoriesGoBySpaceTaken() {
        library.append(photo("receipt", day(2026, 1, 1), 3, .screenshot))
        library.append(photo("me", day(2026, 1, 2), 2, .selfie))
        XCTAssertEqual(ids(.size, .category), [["wedding", "clip"], ["beach", "old", "scan"], ["receipt"], ["me"]])
        XCTAssertEqual(ids(.size, ascending: true, .category), [["me"], ["receipt"], ["old", "beach", "scan"], ["clip", "wedding"]])
        XCTAssertEqual(ids(.date, .category).map(\.count), [2, 3, 1, 1])
    }

    // MARK: Albums. Indexes into `library`: 0 beach, 1 wedding, 2 scan, 3 clip, 4 old.

    private func album(_ title: String, _ members: [Int32], canDelete: Bool = true, _ kind: Album.Kind = .user) -> Album {
        Album(id: title, title: title, kind: kind, edits: canDelete ? .all : [], members: members, items: library)
    }

    func testAnAlbumShowsOnlyItsItems() {
        let t = Timeline(items: library, members: [0, 3, 4], arrangement: .init(sort: .size, grouping: .none), calendar: calendar)
        XCTAssertEqual((0..<t.count).map { t[$0].id }, ["clip", "beach", "old"])
        XCTAssertEqual(t.totalBytes, 16_500_000)
        XCTAssertEqual(Timeline(items: library, members: [], arrangement: .init()).count, 0)
    }

    func testAlbumsSortEachWayAndKeepAutomaticOnesApart() {
        let albums = [album("Trip 10", [0]), album("Trip 2", [3, 4, 2]), album("Party", [1]), album("Selfies", [0, 1], .automatic)]
        func titles(_ sort: AlbumSort) -> [String] { AlbumShelf(albums: albums, sort: sort).user.map(\.title) }
        XCTAssertEqual(titles(.size), ["Party", "Trip 2", "Trip 10"])
        XCTAssertEqual(titles(.count), ["Trip 2", "Party", "Trip 10"])
        XCTAssertEqual(titles(.newest), ["Trip 10", "Party", "Trip 2"])
        XCTAssertEqual(titles(.name), ["Party", "Trip 2", "Trip 10"])
        XCTAssertEqual(AlbumShelf(albums: albums, sort: .size).automatic.map(\.title), ["Selfies"])
    }

    func testAlbumCoverIsItsNewestItem() {
        XCTAssertEqual(album("a", [4, 3, 0, 1]).cover, 0)
        XCTAssertNil(album("empty", []).cover)
    }

    func testDeletingAlbumsCountsAnItemInTwoOfThemOnce() {
        let shelf = AlbumShelf(albums: [album("A", [0, 1]), album("B", [1, 3]), album("C", [3, 4])], sort: .name)
        let removal = AlbumRemoval(ids: ["A", "B"], shelf: shelf, items: library)
        XCTAssertEqual(removal.albums.map(\.title), ["A", "B"])
        XCTAssertEqual(removal.members.map { library[Int($0)].id }, ["beach", "wedding", "clip"])
        XCTAssertEqual(removal.bytes, 1_516_000_000)
        XCTAssertEqual(removal.sharedCount, 1)
    }

    func testOnlyDeletableAlbumsAreEverRemoved() {
        let shelf = AlbumShelf(albums: [album("Synced", [0], canDelete: false), album("Selfies", [1], .automatic), album("Mine", [4])], sort: .name)
        let removal = AlbumRemoval(ids: ["Synced", "Selfies", "Mine", "gone"], shelf: shelf, items: library)
        XCTAssertEqual(removal.albums.map(\.title), ["Mine"])
        XCTAssertEqual(removal.members, [4])
    }

    func testHiddenGroupsKeepTheirTotalsAndAreSkipped() {
        // [wedding, beach, scan], [clip], [old]
        let t = timeline(.init(sort: .size, grouping: .year))
        let hidden = t.hiding([t.sections[1].key.name])
        XCTAssertEqual(hidden.sections.map(\.isHidden), [false, true, false])
        XCTAssertEqual(hidden.sections.map(\.shownCount), [3, 0, 1])
        XCTAssertEqual(hidden.sections.map(\.bytes), t.sections.map(\.bytes))
        XCTAssertEqual(hidden.shownIndex(from: 2, step: 1).map { hidden[$0].id }, "old")
        XCTAssertEqual(hidden.shownIndex(from: 4, step: -1).map { hidden[$0].id }, "scan")
        XCTAssertNil(hidden.shownIndex(from: 4, step: 1))
        XCTAssertNil(hidden.shownIndex(from: 0, step: -1))
        XCTAssertEqual(hidden.hiding([]).sections, t.sections)
    }

    func testEveryGroupHasItsOwnName() {
        var names: [String] = []
        for grouping in Arrangement.Grouping.allCases {
            names += timeline(.init(sort: .size, grouping: grouping)).sections.map(\.key.name).filter { $0 != "undated" }
        }
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testOnlyTheUsersOwnEmptyAlbumsCountAsEmpty() {
        let shelf = AlbumShelf(albums: [
            album("Nothing", []), album("One video", [1]), album("Synced", [], canDelete: false), album("From iOS", [], .automatic),
        ], sort: .size)
        XCTAssertEqual(shelf.emptyAlbums.map(\.title), ["Nothing"])
    }

    func testFavoritesFilterWorksAloneAndWithAKind() {
        library[0].isFavorite = true // beach, a photo
        library[1].isFavorite = true // wedding, a video
        var wanted = Arrangement(sort: .size, grouping: .none)
        wanted.favoritesOnly = true
        XCTAssertEqual((0..<timeline(wanted).count).map { timeline(wanted)[$0].id }, ["wedding", "beach"])
        wanted.filter = .videos
        XCTAssertEqual(timeline(wanted).count, 1)
        XCTAssertEqual(timeline(wanted)[0].id, "wedding")
    }

    func testSettingsFromAnOlderVersionStillLoad() throws {
        let old = Data(#"{"sort":"date","ascending":true,"grouping":"month","filter":"videos"}"#.utf8)
        let read = try JSONDecoder().decode(Arrangement.self, from: old)
        XCTAssertEqual(read, Arrangement(sort: .date, ascending: true, grouping: .month, filter: .videos))
        var next = read
        next.favoritesOnly = true
        XCTAssertEqual(try JSONDecoder().decode(Arrangement.self, from: JSONEncoder().encode(next)), next)
    }

    private func timeline(_ arrangement: Arrangement) -> Timeline {
        Timeline(items: library, arrangement: arrangement, calendar: calendar)
    }

    func testPickingAGroupPicksExactlyThatGroup() {
        let t = timeline(.init(sort: .size, grouping: .year))
        var picked = Selection(t)
        picked.toggle(section: 0)
        XCTAssertEqual(picked.items.map(\.id), ["wedding", "beach", "scan"])
        XCTAssertEqual(picked.bytes, 1_504_000_000)
        XCTAssertTrue(picked.holdsAll(ofSection: 0))
        XCTAssertFalse(picked.holdsAll(ofSection: 1))

        picked.remove(0, section: 0)
        XCTAssertEqual(picked.items.map(\.id), ["beach", "scan"])
        XCTAssertFalse(picked.holdsAll(ofSection: 0))
        picked.toggle(section: 0)
        picked.toggle(section: 0)
        XCTAssertEqual(picked.count, 0)
        XCTAssertEqual(picked.bytes, 0)
    }

    func testPickingTwiceCountsOnce() {
        var picked = Selection(timeline(.init()))
        picked.insert(0, section: 0)
        picked.insert(0, section: 0)
        XCTAssertEqual(picked.count, 1)
        XCTAssertEqual(picked.bytes, 1_500_000_000)
    }

    /// The picks feed Delete, so a new order must keep the same items and never the same places.
    func testPicksFollowTheItemsIntoANewOrderAndDropHiddenOnes() {
        var picked = Selection(timeline(.init(sort: .size, grouping: .none)))
        picked.insert(0, section: 0) // wedding
        picked.insert(2, section: 0) // beach
        let byDate = picked.moved(to: timeline(.init(sort: .date, ascending: true, grouping: .year)))
        XCTAssertEqual(Set(byDate.items.map(\.id)), ["wedding", "beach"])
        XCTAssertEqual(byDate.bytes, 1_504_000_000)

        let videosOnly = byDate.moved(to: timeline(.init(sort: .size, grouping: .none, filter: .videos)))
        XCTAssertEqual(videosOnly.items.map(\.id), ["wedding"])
        XCTAssertEqual(videosOnly.bytes, 1_500_000_000)
    }

    func testChangingTheSortTakesAMatchingGroupAlong() {
        var a = Arrangement(sort: .size, grouping: .size)
        a.setSort(.date)
        XCTAssertEqual(a.grouping, .month)
        a.grouping = .length
        a.setSort(.size)
        XCTAssertEqual(a.grouping, .length)
    }

    private let grid = GridGeometry(width: 402, columns: 4, style: GridStyle(spacing: 2, lineSpacing: 2), headerHeight: 50, counts: [5, 0, 9], scale: 3)

    func testGridTilesTheWidth() {
        let first = grid.itemFrame(section: 0, row: 0), last = grid.itemFrame(section: 0, row: 3)
        XCTAssertEqual(first.minX, 0)
        XCTAssertEqual(last.maxX, 402, accuracy: 0.001)
        XCTAssertEqual(grid.itemFrame(section: 0, row: 4).minY, first.maxY + 2, accuracy: 0.001)
        XCTAssertEqual(grid.headerFrame(section: 1).minY, grid.itemFrame(section: 0, row: 4).maxY + 2, accuracy: 0.001)
    }

    /// Checks the arithmetic lookup against a plain scan over every frame.
    func testVisibleFindsEveryCellThatTouchesTheSpan() {
        for y in stride(from: CGFloat(-120), to: grid.contentHeight + 120, by: 7) {
            let found = grid.visible(minY: y, maxY: y + 160)
            let foundSet = Set(found.flatMap { f in f.rows.map { "\(f.section)-\($0)" } })
            for (section, count) in [5, 0, 9].enumerated() {
                for row in 0..<count {
                    let frame = grid.itemFrame(section: section, row: row)
                    if frame.maxY > y && frame.minY < y + 160 {
                        XCTAssertTrue(foundSet.contains("\(section)-\(row)"), "missing \(section)-\(row) at \(y)")
                    }
                }
            }
            XCTAssertLessThanOrEqual(foundSet.count, 5 * 4)
        }
    }

    func testFirstItemClampsToRealItems() {
        XCTAssertEqual(grid.firstItem(atY: -50)?.row, 0)
        XCTAssertEqual(grid.firstItem(atY: 99_999)?.section, 2)
        XCTAssertEqual(grid.firstItem(atY: 99_999)?.row, 8)
        XCTAssertNil(GridGeometry(width: 402, columns: 4, style: GridStyle(spacing: 2, lineSpacing: 2), headerHeight: 50, counts: [], scale: 3).firstItem(atY: 0))
    }

    func testTheNearestItemIsNeverAHeaderOrPastTheEnd() {
        let cell = { (section: Int, row: Int) in self.grid.itemFrame(section: section, row: row) }
        for (section, count) in [5, 0, 9].enumerated() {
            for row in 0..<count {
                let found = grid.item(near: CGPoint(x: cell(section, row).midX, y: cell(section, row).midY))
                XCTAssertEqual(found?.section, section)
                XCTAssertEqual(found?.row, row)
            }
        }
        XCTAssertEqual(grid.item(near: CGPoint(x: 390, y: cell(0, 4).midY))?.row, 4, "Beside a row that ends early")
        XCTAssertEqual(grid.item(near: CGPoint(x: 5, y: 99_999))?.row, 8, "Below everything")
        XCTAssertNil(grid.item(near: CGPoint(x: 5, y: grid.headerFrame(section: 2).midY)))
        XCTAssertNil(grid.item(near: CGPoint(x: 5, y: -20)))
        let plain = GridGeometry(width: 402, columns: 4, style: grid.style, headerHeight: 0, counts: [9], scale: 3)
        XCTAssertEqual(plain.item(near: CGPoint(x: -5, y: -20))?.row, 0)
    }

    private let covers = GridStyle(spacing: 14, lineSpacing: 18, margin: 16, caption: 42, isSteady: true)

    func testCoversKeepTheirMarginsAndCaptions() {
        let albums = GridGeometry(width: 393, columns: 2, style: covers, headerHeight: 46, counts: [3, 4], scale: 3)
        let first = albums.itemFrame(section: 0, row: 0), second = albums.itemFrame(section: 0, row: 1)
        XCTAssertEqual(first.minX, 16)
        XCTAssertEqual(second.minX - first.maxX, 14, accuracy: 0.001)
        XCTAssertEqual(second.maxX, 393 - 16, accuracy: 0.001)
        XCTAssertEqual(first.height, first.width + 42, accuracy: 0.001)
        XCTAssertEqual(albums.itemFrame(section: 0, row: 2).minY, first.maxY + 18, accuracy: 0.001)
    }

    /// Between two counts both grids are drawn on top of each other, so everything has to coincide.
    func testTwoGridsOfCoversLineUpAnywhereInAZoom() {
        for columns in stride(from: 1.0, through: 2, by: 0.125) {
            var sides: [CGFloat] = [], rows: [CGFloat] = [], gaps: [CGFloat] = []
            for count in [1, 2] {
                let k = covers.scale(of: count, as: columns, width: 393)
                let grid = GridGeometry(width: 393, columns: count, style: covers.undoing(k), headerHeight: 46 / k,
                                        counts: [9], scale: 3)
                sides.append(grid.side * k)
                rows.append((grid.itemFrame(section: 0, row: count).minY - grid.itemFrame(section: 0, row: 0).minY) * k)
                gaps.append(grid.itemFrame(section: 0, row: 0).minX * k)
                if Double(count) == columns { XCTAssertEqual(k, 1, accuracy: 1e-9) }
            }
            XCTAssertEqual(sides[0], sides[1], accuracy: 0.001)
            XCTAssertEqual(rows[0], rows[1], accuracy: 0.001)
            XCTAssertEqual(rows[0], sides[0] + 42 + 18, accuracy: 0.001)
            for gap in gaps { XCTAssertEqual(gap, 16, accuracy: 0.001) }
        }
    }

    func testASweepPicksTheRunUnderTheFingerAndGivesBackWhatItLeaves() {
        let t = timeline(.init(sort: .size, grouping: .none))
        var before = Selection(t)
        before.insert(3, section: 0)
        var picked = before, sweep = Sweep(from: 1)
        let picks = { (flats: [Int]) in Set(picked.items.map(\.id)) == Set(flats.map { t[$0].id }) }
        picked.follow(sweep.start, adds: true, before: before)
        XCTAssertTrue(picks([1, 3]))
        XCTAssertNil(sweep.reach(1))
        picked.follow(sweep.reach(3)!, adds: true, before: before)
        XCTAssertTrue(picks([1, 2, 3]))
        picked.follow(sweep.reach(2)!, adds: true, before: before)
        XCTAssertTrue(picks([1, 2, 3]), "3 was picked before the sweep")
        picked.follow(sweep.reach(0)!, adds: true, before: before)
        XCTAssertTrue(picks([0, 1, 3]), "To the other side of where it started")
        XCTAssertEqual(picked.bytes, picked.items.reduce(0) { $0 + ($1.bytes ?? 0) })

        // From an item that is picked, a sweep drops items.
        before = picked
        sweep = Sweep(from: 0)
        picked.follow(sweep.start, adds: false, before: before)
        picked.follow(sweep.reach(3)!, adds: false, before: before)
        XCTAssertEqual(picked.count, 0)
        picked.follow(sweep.reach(0)!, adds: false, before: before)
        XCTAssertTrue(picks([1, 3]))
    }

    func testASweepPassesOverHiddenGroups() {
        let all = timeline(.init(sort: .size, grouping: .year))
        XCTAssertGreaterThan(all.sections.count, 1)
        let t = all.hiding([all.sections[1].key.name]), empty = Selection(t)
        var picked = empty, sweep = Sweep(from: 0)
        picked.follow(sweep.start, adds: true, before: empty)
        picked.follow(sweep.reach(t.count - 1)!, adds: true, before: empty)
        XCTAssertEqual(picked.count, t.count - t.sections[1].range.count)
        XCTAssertFalse(picked.holdsAll(ofSection: 1))
        XCTAssertTrue(picked.holdsAll(ofSection: 0))
    }

    /// Pinches to `scale` over `seconds`, lets go, and returns every column count until rest.
    private func zoom(from columns: Double = 4, scale: Double, seconds: Double, pause: Double = 0,
                      isCalm: Bool = false) -> (target: Int, path: [Double], duration: Double) {
        var motion = ZoomMotion(columns: columns, limits: 2...8, at: 0)
        let touches = max(2, Int(seconds * 120)) // As often as a phone reports them.
        for step in 1...touches {
            let t = Double(step) / Double(touches)
            motion.pinch(scale: pow(scale, t), at: seconds * t)
        }
        let target = motion.release(at: seconds + pause, isCalm: isCalm)
        var path = [motion.columns], time = seconds + pause
        while motion.isMoving, path.count < 1000 {
            time += 1 / 120
            motion.advance(to: time)
            path.append(motion.columns)
        }
        return (target, path, time - seconds - pause)
    }

    /// How far past its final size it went, as a share of that size.
    private func overshoot(_ run: (target: Int, path: [Double], duration: Double)) -> Double {
        let sizes = run.path.map { Double(run.target) / $0 }
        return sizes[0] < 1 ? sizes.max()! - 1 : 1 - sizes.min()!
    }

    func testZoomFollowsTheFingersExactly() {
        var motion = ZoomMotion(columns: 4, limits: 2...8, at: 0)
        for (scale, columns) in [(1.0, 4.0), (1.25, 3.2), (1.6, 2.5), (0.8, 5.0), (1.0, 4.0)] {
            motion.pinch(scale: scale, at: scale)
            XCTAssertEqual(motion.columns, columns, accuracy: 1e-9)
        }
        motion.pinch(scale: 4, at: 5)
        XCTAssertLessThan(motion.columns, 2)
        XCTAssertGreaterThan(motion.columns, 1.4)
    }

    func testAFasterPinchBouncesMore() {
        let still = overshoot(zoom(scale: 1.2, seconds: 1, pause: 0.2))
        let slow = overshoot(zoom(scale: 1.2, seconds: 1))
        let medium = overshoot(zoom(scale: 1.2, seconds: 0.12))
        let fast = overshoot(zoom(scale: 1.2, seconds: 0.03))
        XCTAssertLessThan(still, 0.001)
        XCTAssertLessThan(slow, 0.001)
        XCTAssertGreaterThan(fast, medium)
        XCTAssertGreaterThan(fast, 0.01)
        XCTAssertLessThan(fast, 0.06, "The bounce has to stay light")
        XCTAssertLessThan(overshoot(zoom(scale: 1.2, seconds: 0.03, isCalm: true)), overshoot(zoom(scale: 1.2, seconds: 0.03)))
    }

    func testZoomAlwaysSettlesOnWholeColumnsAndSoon() {
        for from in 2...8 {
            for scale in [0.3, 0.7, 0.95, 1.0, 1.1, 1.6, 4] {
                for seconds in [0.05, 0.3, 1.2] {
                    let run = zoom(from: Double(from), scale: scale, seconds: seconds)
                    XCTAssertEqual(run.path.last, Double(run.target))
                    XCTAssertTrue((2...8).contains(run.target))
                    XCTAssertLessThan(run.duration, 0.9)
                    for (a, b) in zip(run.path, run.path.dropFirst()) { XCTAssertLessThan(abs(b / a - 1), 0.12, "A jump") }
                }
            }
        }
    }

    func testZoomShowsOneWholeGridAtRestAndWhileBouncing() {
        var motion = ZoomMotion(columns: 4, limits: 2...8, at: 0)
        XCTAssertEqual(motion.stage, ZoomStage(fewer: 4, mix: 0, blend: 0))
        for step in 1...10 { motion.pinch(scale: pow(1.4, Double(step) / 10), at: Double(step) * 0.008) }
        XCTAssertEqual(motion.release(at: 0.08), 2)
        var time = 0.08, isPast = false
        while motion.isMoving {
            time += 1 / 120
            motion.advance(to: time)
            if motion.columns < 2 { isPast = true }
            if isPast { XCTAssertEqual(motion.stage.blend, 0, "Another grid shows during the bounce") }
        }
        XCTAssertTrue(isPast)
        XCTAssertEqual(motion.stage, ZoomStage(fewer: 2, mix: 0, blend: 0))
    }

    // MARK: Reel

    /// Moves a finger by `distance` in `seconds`, reporting 120 times a second as a phone does.
    private func swipe(_ reel: inout ReelMotion, by distance: Double, in seconds: Double, from start: Double = 0) -> Double {
        let steps = max(1, Int(seconds * 120))
        reel.press(x: 0, at: start)
        for step in 1...steps {
            let now = start + seconds * Double(step) / Double(steps)
            reel.move(x: distance * Double(step) / Double(steps), at: now)
            reel.advance(to: now)
        }
        return start + seconds
    }

    private func settle(_ reel: inout ReelMotion, from start: Double) {
        var now = start
        while reel.isMoving { now += 1 / 120; reel.advance(to: now) }
    }

    func testADragMovesTheReelWithTheFinger() {
        var reel = ReelMotion(length: 24, rate: 30)
        reel.follow(10)
        let end = swipe(&reel, by: -68, in: 0.3)
        XCTAssertEqual(reel.time, 12, accuracy: 0.001)
        reel.lift(at: end + 0.1)
        XCTAssertEqual(reel.time, 12, accuracy: 0.51 / 30)
        reel.press(x: 0, at: 5)
        reel.move(x: -100_000, at: 5.01)
        XCTAssertEqual(reel.time, 24)
        XCTAssertEqual(reel.frame, 719)
    }

    /// The prototype rolled on by the speed divided by 3.2. The speed is learned from a few touches, so a short
    /// flick counts as slightly slower than it was.
    func testAFlickRollsHalfAsFarAsInThePrototype() {
        for speed in [400.0, 1000, 2500] {
            for direction in [-1.0, 1] {
                var reel = ReelMotion(length: 60, rate: 30)
                reel.follow(30)
                let end = swipe(&reel, by: direction * speed * 0.1, in: 0.1), lifted = reel.time
                // The last touch comes a little later and in the same place.
                reel.move(x: direction * speed * 0.1, at: end + 0.008)
                reel.lift(at: end + 0.008)
                XCTAssertTrue(reel.isRolling)
                settle(&reel, from: end)
                XCTAssertEqual((reel.time - lifted) * reel.scale, -direction * speed / 3.2 / 2, accuracy: speed / 6.4 * 0.1)
                XCTAssertEqual(reel.time, reel.middle(of: reel.frame))
            }
        }
    }

    func testASlowOrStoppedFingerLeavesTheReelInPlace() {
        for (speed, pause) in [(40.0, 0.0), (95, 0), (2500, 0.1)] {
            var reel = ReelMotion(length: 60, rate: 30)
            reel.follow(30)
            let end = swipe(&reel, by: -speed * 0.2, in: 0.2), lifted = reel.frame
            reel.lift(at: end + pause)
            settle(&reel, from: end + pause)
            XCTAssertEqual(reel.frame, lifted, "at \(speed)")
        }
        var reel = ReelMotion(length: 60, rate: 30)
        let end = swipe(&reel, by: -250, in: 0.1)
        reel.lift(at: end, isCancelled: true)
        XCTAssertFalse(reel.isRolling, "iOS took the touch away")
        reel.press(x: 0, at: 5)
        reel.move(x: 3, at: 5.012)
        reel.lift(at: 5.02)
        XCTAssertFalse(reel.isRolling, "A tap that shook")
    }

    func testATouchCatchesTheRollAndTheEndsStopIt() {
        var reel = ReelMotion(length: 60, rate: 30)
        reel.follow(30)
        let end = swipe(&reel, by: -200, in: 0.1)
        reel.lift(at: end)
        reel.advance(to: end + 0.05)
        reel.follow(3)
        let caught = reel.time
        XCTAssertGreaterThan(caught, 30)
        reel.press(x: 0, at: end + 0.05)
        reel.advance(to: end + 0.1)
        XCTAssertEqual(reel.time, caught)
        for (start, distance, last) in [(1.0, 250.0, 0), (59, -250, 1799)] {
            reel = ReelMotion(length: 60, rate: 30)
            reel.follow(start)
            let end = swipe(&reel, by: distance, in: 0.1)
            reel.lift(at: end)
            settle(&reel, from: end)
            XCTAssertEqual(reel.frame, last)
        }
    }

    func testARestingFingerOpensTheReelToSingleFrames() {
        for drags in [false, true] {
            var reel = ReelMotion(length: 24, rate: 30)
            reel.follow(10)
            var now = 0.0
            if drags { now = swipe(&reel, by: -50, in: 0.2) } else { reel.press(x: 0, at: 0) }
            let x = drags ? -50.0 : 0, rested = now, still = reel.time
            while now < rested + ReelMotion.hold - 0.02 { now += 1 / 120; reel.advance(to: now) }
            XCTAssertFalse(reel.isOpen)
            while reel.openness < 1 || !reel.isOpen { now += 1 / 120; reel.advance(to: now) }
            while now < rested + 2 { now += 1 / 120; reel.advance(to: now) }
            XCTAssertEqual(reel.time, still, "Opening must not move the video")
            XCTAssertEqual(reel.framesPerTile, 1)
            let before = reel.frame
            for step in 1...56 { reel.move(x: x - Double(step), at: now + Double(step) / 120) }
            XCTAssertEqual(reel.frame, before + 2, "28 points are one frame")
            reel.lift(at: now + 56.0 / 120)
            XCTAssertFalse(reel.isRolling, "Frame by frame never rolls on")
            settle(&reel, from: now + 1)
            XCTAssertEqual(reel.openness, 0)
            XCTAssertEqual(reel.frame, before + 2)
            XCTAssertEqual(reel.time, reel.middle(of: before + 2))
        }
    }

    func testThePlayerDoesNotPullTheReelFromTheFinger() {
        var reel = ReelMotion(length: 24, rate: 30)
        reel.follow(10)
        reel.press(x: 0, at: 0)
        reel.follow(3)
        XCTAssertEqual(reel.time, 10)
        reel.lift(at: 0.1)
        reel.follow(3)
        XCTAssertEqual(reel.time, 3)
    }

    func testAPlaceNamesTheFrameWithinItsSecond() {
        for rate in [15.0, 29.97, 30, 59.94, 240] {
            var reel = ReelMotion(length: 5, rate: rate), last = (second: 0, frame: 0, count: 0)
            for frame in 0..<reel.frames {
                reel.jump(toFrame: frame)
                XCTAssertEqual(reel.frame, frame)
                let place = reel.place
                XCTAssertTrue(place.frame == last.frame + 1 ? place.second == last.second
                                : place.frame == 1 && place.second == last.second + 1 && last.frame == last.count)
                XCTAssertLessThanOrEqual(place.frame, place.count)
                last = place
            }
        }
    }

    func testTheReelCoversTheVideoWithoutGaps() {
        for (length, rate) in [(0.0, 0.0), (0.4, 30.0), (3, 29.97), (24, 30), (75, 15), (600, 59.94), (10_800, 240)] {
            var reel = ReelMotion(length: length, rate: rate)
            XCTAssertLessThanOrEqual(reel.length * reel.scale, 2000.001)
            for share in [0, 0.3, 1] {
                reel.follow(reel.length * share)
                let tiles = reel.tiles(reach: 200)
                XCTAssertFalse(tiles.isEmpty)
                XCTAssertLessThan(tiles.count, 20)
                for (a, b) in zip(tiles, tiles.dropFirst()) { XCTAssertEqual(a.x + a.width, b.x, accuracy: 0.001) }
                XCTAssertTrue(tiles.contains { $0.x <= 0.001 && $0.x + $0.width >= -0.001 }, "Nothing under the playhead")
                XCTAssertTrue(tiles.allSatisfy { $0.frame < reel.frames })
            }
        }
    }

    func testThePicturesOnScreenComeFirstAndEveryOneComesOnce() {
        for (length, rate) in [(0.4, 30.0), (24, 30), (75, 15), (3600, 59.94)] {
            var reel = ReelMotion(length: length, rate: rate)
            reel.follow(length * 0.6)
            let times = reel.pictureTimes(width: 390), half = reel.tileSeconds
            XCTAssertEqual(Set(times).count, times.count)
            XCTAssertEqual(times.count, (reel.frames + reel.framesPerTile - 1) / reel.framesPerTile, "Every tile of the whole video")
            XCTAssertLessThanOrEqual(times.count, 80)
            XCTAssertEqual(times[0], reel.time, accuracy: half, "The one under the playhead leads")
            let onScreen = reel.tiles(reach: 195).map { reel.middle(of: $0.frame) }
            XCTAssertTrue(Set(onScreen).isSubset(of: times.prefix(onScreen.count + 3)))
            if times.count > 40 { XCTAssertGreaterThan(times.prefix(onScreen.count + 16).max()!, length * 0.9, "Then some from all over") }
        }
    }

    func testSingleFramesAreWantedBeforeTheReelOpens() {
        var reel = ReelMotion(length: 24, rate: 30)
        reel.follow(10)
        reel.press(x: 0, at: 0)
        for step in 1...30 { reel.advance(to: Double(step) / 120) }
        XCTAssertFalse(reel.isAboutToOpen)
        for step in 31...48 { reel.advance(to: Double(step) / 120) }
        XCTAssertTrue(reel.isAboutToOpen)
        XCTAssertFalse(reel.isOpen)
        let frames = reel.openFrames(width: 390)
        XCTAssertEqual(frames, 300 - 8..<300 + 9)
        reel.move(x: 20, at: 0.41)
        reel.advance(to: 0.42)
        XCTAssertFalse(reel.isAboutToOpen, "The finger has moved on")
        reel.follow(0)
        reel.lift(at: 0.42)
        reel.jump(toFrame: 0)
        XCTAssertEqual(reel.openFrames(width: 390).lowerBound, 0)
    }

    func testHeartsChangeInPlace() {
        let all = Timeline(items: library, arrangement: .init(sort: .size, grouping: .none), calendar: calendar)
        let hearted = all.setting(isFavorite: true, for: ["clip", "old", "gone"])
        XCTAssertEqual((0..<hearted.count).map { hearted[$0].id }, (0..<all.count).map { all[$0].id })
        XCTAssertEqual((0..<hearted.count).filter { hearted[$0].isFavorite }.map { hearted[$0].id }, ["clip", "old"])
        XCTAssertFalse(hearted.looksSame(as: all))
        XCTAssertTrue(hearted.setting(isFavorite: false, for: ["clip", "old"]).looksSame(as: all))
    }

    /// Favorites and albums have to work on a thousand items in iCloud without fetching one. Everything that changes
    /// the photo library is in one file, so that one must not know how to ask for a picture or a file.
    func testChangesToTheLibraryNeverAskForWhatIsInAnItem() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Heft/App")
        for file in try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" && file.lastPathComponent != "TestAlbums.swift" {
            let code = try String(contentsOf: file, encoding: .utf8), name = file.lastPathComponent
            XCTAssertEqual(code.contains("ChangeRequest"), name == "Library.swift", name)
            guard name == "Library.swift" else { continue }
            for word in ["ImageManager", "ResourceManager", "requestImage", "requestData", "requestAVAsset", "requestPlayerItem",
                         "requestContentEditingInput", "isNetworkAccessAllowed"] {
                XCTAssertFalse(code.contains(word), word)
            }
        }
    }

    private func after(_ events: [LoadState.Event]) -> LoadState {
        events.reduce(into: LoadState.opening) { $0.apply($1) }
    }

    func testDownloadProgressOnlyMovesForward() {
        XCTAssertEqual(after([.progress(0.4), .progress(0.2)]), .downloading(0.4))
        XCTAssertEqual(after([.progress(7)]), .downloading(1))
        XCTAssertEqual(after([.progress(.nan)]), .downloading(0))
    }

    func testLateEventsDoNotUndoAFinishedOrFailedLoad() {
        XCTAssertEqual(after([.progress(0.9), .finished, .progress(0.95)]), .ready)
        XCTAssertEqual(after([.finished, .error("offline")]), .ready)
        XCTAssertEqual(after([.error("offline"), .progress(0.5)]), .failed("offline"))
        XCTAssertEqual(after([.error("offline"), .retry, .progress(0.1)]), .downloading(0.1))
    }

    func testLabels() {
        XCTAssertEqual(Labels.length(7.4), "0:07")
        XCTAssertEqual(Labels.length(750), "12:30")
        XCTAssertEqual(Labels.length(3723), "1:02:03")
        XCTAssertEqual(Labels.count(1), "1 item")
        XCTAssertEqual(Labels.position(library[2], sort: .size), "Not read yet")
        XCTAssertEqual(Labels.position(library[0], sort: .length), "Photos")
    }
}
