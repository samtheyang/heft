import XCTest

/// Uses the app the way a person does, on the library that tools/smoke_test.sh fills.
/// Saves a screenshot of each step to $SHOTS_DIR.
final class WalkthroughTests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var step = 0

    private func shot(_ name: String) {
        step += 1
        let data = XCUIScreen.main.screenshot().pngRepresentation
        guard let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent(String(format: "%02d-%@.png", step, name))
        XCTAssertNoThrow(try data.write(to: url))
    }

    /// Asks tools/smoke_test.sh to record the screen. Motion cannot be judged from screenshots.
    /// Nil ends the recording.
    private func record(_ name: String?) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let files = FileManager.default, signal = folder + "/record"
        if let name = name {
            files.createFile(atPath: signal, contents: Data(name.utf8))
            wait("the recording starts") { files.fileExists(atPath: signal + "ing") }
        } else {
            try? files.removeItem(atPath: signal)
            wait("the recording is saved") { !files.fileExists(atPath: signal + "ing") }
        }
    }

    private var cells: XCUIElementQuery { app.collectionViews.cells }

    private func button(startingWith text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// Goes on the moment `condition` holds. There are no fixed pauses in these tests. The limit only
    /// ends a test that is stuck, and reaching it is a failure.
    private func wait(_ what: String, limit: TimeInterval = 60, line: UInt = #line, until condition: () -> Bool) {
        let end = Date(timeIntervalSinceNow: limit)
        while !condition() {
            guard Date() < end else {
                shot("stuck")
                return XCTFail("Never happened: \(what)", line: line)
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        wait("\(element) can be tapped", line: line) { element.exists && element.isHittable }
        element.tap()
    }

    /// The pill's label names the choice, so it tells when the choice has been made.
    private func choose(_ item: String, from menu: String, line: UInt = #line) {
        tap(button(startingWith: menu), line: line)
        tap(app.buttons[item].firstMatch, line: line)
        wait("the \(menu) menu closes", line: line) { !app.buttons[item].firstMatch.exists && button(startingWith: menu).isHittable }
    }

    /// The first launch also waits until Photos hands out file sizes. A new simulator can take minutes before
    /// it does, and until then every test that looks at a size would fail one after the other.
    private static var photosAnswer = false

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = arguments
        app.launch()
        let allow = springboard.buttons["Allow Full Access"]
        wait("the grid or the question about access") { cells.firstMatch.exists || allow.exists }
        if allow.exists { allow.tap() }
        wait("the grid") { cells.firstMatch.exists }
        guard !Self.photosAnswer else { return }
        wait("Photos hands out file sizes", limit: 900) { totals.exists }
        Self.photosAnswer = totals.exists
    }

    /// iOS asks in its own window before anything is deleted. `question` is part of what it says.
    private func allowDelete(_ question: String, line: UInt = #line) {
        let text = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", question)).firstMatch
        wait("iOS asks to delete \(question)", line: line) { text.exists }
        shot("confirm")
        tap(springboard.buttons["Delete"].firstMatch, line: line)
    }

    /// Every pill holds one line of text, whatever its neighbours are.
    private func checkPills(line: UInt = #line) {
        let labels = "label BEGINSWITH 'Sort by' OR label BEGINSWITH 'Group by' OR label BEGINSWITH 'Show ' OR label CONTAINS ' empty album'"
        for pill in app.buttons.matching(NSPredicate(format: labels)).allElementsBoundByIndex {
            XCTAssertLessThan(pill.frame.height, 44, "\(pill.label) wraps", line: line)
            XCTAssertGreaterThan(pill.frame.width, pill.frame.height, "\(pill.label) is squashed", line: line)
        }
    }

    /// `top` is the label of the very first item.
    private func scrollUp(to top: String, line: UInt = #line) {
        for _ in 0..<12 where cells.firstMatch.label != top { app.swipeDown(velocity: .fast) }
        XCTAssertEqual(cells.firstMatch.label, top, "Scrolling up ends at the first item", line: line)
    }

    private var headers: XCUIElementQuery {
        app.collectionViews.buttons.matching(NSPredicate(format: "value IN {'Shown', 'Hidden'}"))
    }

    private func album(_ title: String) -> XCUIElement {
        cells.matching(NSPredicate(format: "label BEGINSWITH %@", title + ",")).firstMatch
    }

    /// "69 items · 30.1 MB"
    private var totals: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' items · '")).firstMatch
    }

    private func open(_ tab: String) {
        tap(app.tabBars.buttons[tab].firstMatch)
        if tab == "Albums" { wait("the albums") { app.staticTexts["From iOS"].exists || app.staticTexts["My Albums"].exists } } else { wait("the library") { totals.exists } }
    }

    // MARK: Tests

    func test1Library() {
        continueAfterFailure = true
        launch()
        // Largest first by default, once the sizes are in.
        wait("the largest item first") { cells.firstMatch.label.contains("MB") }
        checkPills()
        shot("by-size")

        let top = cells.firstMatch.label
        app.swipeUp(velocity: .fast)
        wait("the grid scrolls") { cells.firstMatch.label != top }
        shot("scrolled")
        scrollUp(to: top)

        choose("Date", from: "Sort by")
        wait("groups by month") { headers.firstMatch.label.contains("20") }
        shot("by-date")
        choose("Length", from: "Sort by")
        choose("Length", from: "Group by")
        wait("the longest video first") { cells.firstMatch.label.hasPrefix("Video") }
        shot("by-length")

        let width = cells.firstMatch.frame.width
        app.collectionViews.firstMatch.pinch(withScale: 0.5, velocity: -1)
        wait("smaller cells") { cells.firstMatch.frame.width < width }
        shot("pinched")
        app.collectionViews.firstMatch.pinch(withScale: 2, velocity: 1)
        wait("cells as before") { cells.firstMatch.frame.width >= width }
        record("zoom")
        // Slow and quick pinches. Each has to end on whole columns that fill the screen.
        for (scale, velocity) in [(1.4, 0.4), (0.7, -0.4), (1.5, 9.0), (0.6, -9.0), (1.5, 3.0)] {
            app.collectionViews.firstMatch.pinch(withScale: scale, velocity: velocity)
            wait("the zoom settles") {
                let columns = app.frame.width / (cells.firstMatch.frame.width + 2)
                return cells.firstMatch.isHittable && abs(columns - columns.rounded()) < 0.05
            }
        }
        choose("None", from: "Group by")
        app.collectionViews.firstMatch.pinch(withScale: 1.5, velocity: 0.5)
        app.collectionViews.firstMatch.pinch(withScale: 0.6, velocity: -6)
        choose("Length", from: "Group by")
        record(nil)
        shot("zoomed-grid")

        tap(cells.firstMatch)
        wait("the video plays") { app.buttons["Pause"].exists }
        shot("video")
        let facts = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch
        while facts.label.components(separatedBy: " · ").count > 2 {
            let last = facts.label
            app.swipeLeft()
            wait("the next page") { facts.label != last }
        }
        shot("photo")
        let photos = app.images.matching(NSPredicate(format: "label == 'Photo'"))
        let widest = { photos.allElementsBoundByIndex.map(\.frame.width).max() ?? 0 }
        app.pinch(withScale: 3, velocity: 2)
        wait("the photo is zoomed in") { widest() > app.frame.width * 1.5 }
        shot("zoomed")
        // A pinch would start on the bars.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        wait("the photo fits again") { widest() < app.frame.width * 1.1 }

        tap(app.buttons["Info"])
        wait("the facts") { app.staticTexts["Megapixels"].exists }
        shot("info")
        tap(app.buttons["Done"].firstMatch)
        tap(app.buttons["Back"].firstMatch)
        wait("the viewer closes") { button(startingWith: "Sort by").exists && button(startingWith: "Sort by").isHittable }
    }

    /// Runs before the tests that delete, on the longest video: 75 seconds at 15 frames per second.
    func test1Scrubbing() {
        launch()
        choose("Length", from: "Sort by")
        wait("the longest video first") { cells.firstMatch.label.hasPrefix("Video") }
        tap(cells.firstMatch)
        wait("the video plays") { app.buttons["Pause"].exists }
        let reel = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Position'")).firstMatch
        // "0:41, frame 3 of 15, of 1:15"
        let frame = { () -> Int in
            let parts = (reel.value as? String ?? "").components(separatedBy: CharacterSet(charactersIn: ":, ")).compactMap(Int.init)
            return parts.count > 3 ? (parts[0] * 60 + parts[1]) * parts[3] + parts[2] - 1 : -1
        }
        wait("the reel knows the frame rate") { (reel.value as? String ?? "").contains("of 15,") }
        record("scrub")
        let facts = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch, page = facts.label
        let middle = reel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        /// How many frames the video moved by, once the reel has come to rest.
        func drag(_ distance: CGFloat, holding: TimeInterval = 0, velocity: XCUIGestureVelocity) -> Int {
            let start = frame()
            middle.press(forDuration: holding, thenDragTo: middle.withOffset(CGVector(dx: distance, dy: 0)),
                         withVelocity: velocity, thenHoldForDuration: 0)
            var last = -1, same = 0
            wait("the reel comes to rest") {
                let now = frame()
                (last, same) = (now, now == last ? same + 1 : 0)
                return same == 4
            }
            return last - start
        }
        middle.tap()
        wait("a touch on the reel stops the video") { app.buttons["Play"].exists }

        // 75 seconds are 2000 points, so 160 points are 90 frames. A flick adds its speed / 6.4 in points.
        XCTAssertEqual(drag(-160, velocity: 80), 90, accuracy: 5, "A slow drag stays where it is left")
        for velocity in [XCUIGestureVelocity(600), 1000] {
            let full = Int(velocity.rawValue / 6.4 / 160 * 90), moved = drag(-160, velocity: velocity)
            XCTAssertTrue((90 + full / 2...90 + full * 5 / 4).contains(moved), "\(moved) at \(velocity.rawValue)")
        }
        XCTAssertLessThan(drag(160, velocity: 1000), -110)
        shot("reel")
        // Open, the same distance is less than 6 frames.
        XCTAssertEqual(drag(-160, holding: 1, velocity: 100), 160 / 28, accuracy: 1)
        XCTAssertEqual(drag(160, holding: 1, velocity: 100), -160 / 28, accuracy: 1)
        XCTAssertTrue(app.buttons["Play"].exists, "It stays paused")
        XCTAssertEqual(facts.label, page, "A drag on the reel must not turn the page")
        while frame() > 0 { _ = drag(190, velocity: 2000) }
        shot("reel-start")
        while frame() < 75 * 15 - 1 { _ = drag(-190, velocity: 2000) }
        shot("reel-end")
        record(nil)
        // From the very end it starts over.
        tap(app.buttons["Play"])
        wait("the video plays again") { app.buttons["Pause"].exists && (5..<500).contains(frame()) }
        tap(app.buttons["Back"].firstMatch)
        wait("the viewer closes") { button(startingWith: "Sort by").exists && button(startingWith: "Sort by").isHittable }
    }

    func test2Groups() {
        continueAfterFailure = true
        launch()
        choose("Size", from: "Sort by")
        choose("Category", from: "Group by")
        wait("groups by category") { headers.firstMatch.label.contains("Other") }
        shot("by-category")
        let firstCell = cells.firstMatch.label
        XCTAssertEqual(headers.firstMatch.value as? String, "Shown")
        tap(headers.firstMatch)
        wait("the group is hidden") { headers.firstMatch.value as? String == "Hidden" && cells.firstMatch.label != firstCell }
        shot("one-hidden")

        app.terminate()
        launch()
        wait("the group is still hidden after a relaunch") { headers.firstMatch.value as? String == "Hidden" }
        shot("still-hidden")
        tap(headers.firstMatch)
        wait("the group is back") { cells.firstMatch.label == firstCell }

        choose("Hide All Groups", from: "Group by")
        wait("every group is hidden") { cells.count == 0 && headers.count >= 3 }
        shot("all-hidden")
        XCTAssertTrue(headers.matching(NSPredicate(format: "label CONTAINS 'Panoramas'")).firstMatch.exists)
        choose("Show All Groups", from: "Group by")
        wait("every group is back") { cells.firstMatch.exists && cells.firstMatch.label == firstCell }
        choose("Size", from: "Group by")
    }

    /// Every launch logs how many sizes it had to read. tools/smoke_test.sh checks that only the first
    /// one read any. This adds two launches with nothing changed, one of them right after a force quit.
    func test3SizesAreRemembered() {
        for _ in 0..<2 {
            launch()
            XCTAssertFalse(cells.firstMatch.label.contains("not read"))
            // The albums are read after the line is logged.
            open("Albums")
            app.terminate()
        }
    }

    /// Holding and moving picks a run of items, and so does moving sideways once the user is picking.
    func test3SweepPicking() {
        continueAfterFailure = true
        launch()
        choose("Size", from: "Sort by")
        choose("None", from: "Group by")
        let top = cells.firstMatch.label
        let columns = { Int((self.app.frame.width / (self.cells.firstMatch.frame.width + 2)).rounded()) }
        // Few enough in a row that the library does not fit on the screen.
        for _ in 0..<8 where columns() > 3 {
            let last = columns()
            app.collectionViews.firstMatch.pinch(withScale: 1.5, velocity: 2)
            wait("larger cells") { columns() < last }
        }
        // It grew around the fingers, so the first row may be above the screen now.
        scrollUp(to: top)
        let count = columns(), first = cells.firstMatch.frame
        let place = { (index: Int) -> XCUICoordinate in
            self.app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: first.midX + CGFloat(index % count) * (first.width + 2), dy: first.midY + CGFloat(index / count) * (first.height + 2)))
        }
        let total = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' selected · '")).firstMatch
        let picked = { () -> Int in
            guard total.exists else { return 0 }
            return Int(total.label.prefix { $0.isNumber }) ?? 0
        }

        record("sweep")
        place(1).press(forDuration: 1, thenDragTo: place(count + 1), withVelocity: .slow, thenHoldForDuration: 0)
        wait("a hold and a move pick every item on the way") { picked() == count + 1 }
        shot("swept")
        // From a picked item it drops them instead. No hold this time.
        place(count).press(forDuration: 0, thenDragTo: place(count + 1), withVelocity: .default, thenHoldForDuration: 0)
        wait("a sideways move drops them") { picked() == count - 1 }

        app.swipeUp()
        wait("the grid still scrolls") { cells.firstMatch.label != top }
        XCTAssertEqual(picked(), count - 1, "Scrolling must not pick anything")
        scrollUp(to: top)

        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        place(0).press(forDuration: 0.6, thenDragTo: bottom, withVelocity: .default, thenHoldForDuration: 2)
        wait("the grid scrolls along") { cells.firstMatch.label != top }
        XCTAssertGreaterThan(picked(), cells.count, "Items that have scrolled away are picked too")
        shot("swept-far")
        record(nil)
        tap(app.buttons["Cancel"].firstMatch)
        wait("nothing is picked") { !total.exists }
        choose("Size", from: "Group by")
    }

    func test4DeleteItem() {
        continueAfterFailure = true
        launch()
        choose("Videos", from: "Show")
        wait("only videos") { cells.allElementsBoundByIndex.allSatisfy { $0.label.hasPrefix("Video") } }
        let before = cells.count
        let target = cells.element(boundBy: before - 1).label
        tap(app.buttons["Select"])
        tap(cells.element(boundBy: before - 1))
        wait("one is picked") { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1 selected'")).firstMatch.exists }
        shot("picked")
        tap(app.buttons["Delete"].firstMatch)
        allowDelete("this video")
        wait("exactly that one goes") {
            cells.matching(NSPredicate(format: "label == %@", target)).count == 0 && cells.count == before - 1
        }
        shot("deleted")
        choose("All", from: "Show")
    }

    /// tools/smoke_test.sh cannot make albums, so this one does.
    func test5Albums() {
        continueAfterFailure = true
        launch(["-MakeTestAlbums", "YES"])
        open("Albums")
        wait("the test albums") { ["Trip", "Party", "Single", "Empty", "Also Empty"].allSatisfy { album($0).exists } }
        checkPills()
        shot("albums")

        // Zooming works as in the library. It ends with covers as large as before.
        let width = { self.cells.firstMatch.frame.width }, before = width()
        record("albums-zoom")
        app.collectionViews.firstMatch.pinch(withScale: 0.6, velocity: -1)
        wait("smaller covers") { width() < before - 20 }
        shot("albums-smaller")
        for _ in 0..<8 where abs(width() - before) > 2 {
            let last = width(), isSmaller = last < before
            app.collectionViews.firstMatch.pinch(withScale: isSmaller ? 1.4 : 0.7, velocity: isSmaller ? 1 : -1)
            wait("the covers change") { abs(width() - last) > 2 }
        }
        record(nil)
        XCTAssertEqual(width(), before, accuracy: 2)
        // It grew around the fingers, so the first album may be above the screen now.
        app.swipeDown()

        tap(album("Trip"))
        wait("the album opens") { button(startingWith: "Group by").exists && cells.count == 6 }
        checkPills()
        shot("album")
        tap(cells.firstMatch)
        wait("the viewer") { app.buttons["Info"].exists && app.buttons["Info"].isHittable }
        shot("album-viewer")
        tap(app.buttons["Back"].firstMatch)
        wait("the viewer closes") { button(startingWith: "Group by").exists && button(startingWith: "Group by").isHittable }
        tap(app.navigationBars.buttons.firstMatch)
        wait("the albums") { album("Party").exists }

        // One tap removes the empty ones.
        tap(app.buttons["Delete 2 empty albums"].firstMatch)
        allowDelete("2 albums")
        wait("the empty albums go") { !album("Empty").exists && !album("Also Empty").exists }
        wait("the button goes with them") { !button(startingWith: "Delete ").exists }
        shot("empty-deleted")
        for title in ["Trip", "Party", "Single"] { XCTAssertTrue(album(title).exists, "\(title) was not empty") }

        // Albums only. Their photos stay.
        open("Library")
        let library = totals.label
        open("Albums")
        choose("Name", from: "Sort by")
        wait("Single comes right after Party") { album("Party").frame.minX < album("Single").frame.minX || album("Party").frame.minY < album("Single").frame.minY }
        tap(app.buttons["Select"].firstMatch)
        album("Party").press(forDuration: 0.6, thenDragTo: album("Single"))
        wait("one sweep picks both") { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '2 albums'")).firstMatch.exists }
        shot("albums-picked")
        tap(app.buttons["Delete"].firstMatch)
        wait("the choices") { app.buttons["Delete 2 Albums"].firstMatch.exists }
        shot("albums-choices")
        tap(app.buttons["Delete 2 Albums"].firstMatch)
        allowDelete("2 albums")
        wait("both albums go") { !album("Party").exists && !album("Single").exists }
        shot("albums-deleted")
        XCTAssertTrue(album("Trip").exists)
        open("Library")
        XCTAssertEqual(totals.label, library, "Deleting albums must keep their items")

        // Album and items. iOS asks once for the album and once for its photos.
        open("Albums")
        tap(app.buttons["Select"].firstMatch)
        tap(album("Trip"))
        tap(app.buttons["Delete"].firstMatch)
        tap(app.buttons["Delete 1 Album and 6 Items"].firstMatch)
        wait("the warning") { app.buttons["Delete 6 Items"].firstMatch.exists }
        shot("albums-warning")
        tap(app.buttons["Delete 6 Items"].firstMatch)
        allowDelete("the album")
        allowDelete("6 photos")
        wait("the album goes") { !album("Trip").exists }
        shot("album-and-items-deleted")
        open("Library")
        wait("its items go") { totals.label != library }
        shot("library-after")
    }

    func test6Favorites() {
        continueAfterFailure = true
        launch()
        choose("Favorites Only", from: "Show")
        wait("a message about having none") { app.staticTexts["No favorites"].exists }
        shot("no-favorites")
        tap(app.buttons["Show All"].firstMatch)
        wait("everything again") { cells.firstMatch.exists }

        let target = cells.firstMatch.label
        tap(cells.firstMatch)
        tap(app.buttons["Favorite"].firstMatch)
        wait("the heart fills") { app.buttons["Remove from favorites"].exists }
        tap(app.buttons["Back"].firstMatch)
        choose("Favorites Only", from: "Show")
        wait("only the favorite") { cells.count == 1 && cells.firstMatch.label == target + ", Favorite" }
        XCTAssertTrue(button(startingWith: "Show Favorites").exists)
        checkPills()
        shot("favorites")
        XCTAssertTrue(target.hasPrefix("Video"))
        choose("Videos", from: "Show")
        wait("a favorite video is both") { cells.count == 1 && button(startingWith: "Show Favorite Videos").exists }
        choose("All", from: "Show")
        choose("Favorites Only", from: "Show")
        wait("everything again") { cells.count > 1 }
    }
}
