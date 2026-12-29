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

    private var cells: XCUIElementQuery { app.collectionViews.cells }

    private func button(startingWith text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    private func choose(_ item: String, from menu: String) {
        button(startingWith: menu).tap()
        let choice = app.buttons[item].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "No \(item) in \(menu)")
        choice.tap()
        sleep(1)
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = arguments
        app.launch()
        let allow = springboard.buttons["Allow Full Access"]
        if allow.waitForExistence(timeout: arguments.isEmpty ? 15 : 2) { allow.tap() }
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "The grid is empty")
    }

    /// iOS asks in its own window before anything is deleted.
    private func allowDelete() {
        let confirm = springboard.buttons["Delete"].firstMatch
        guard confirm.waitForExistence(timeout: 8) else {
            shot("no-confirm")
            return XCTFail("iOS did not ask before deleting")
        }
        shot("confirm")
        confirm.tap()
    }

    private var headers: XCUIElementQuery {
        app.collectionViews.buttons.matching(NSPredicate(format: "value IN {'Shown', 'Hidden'}"))
    }

    private func album(_ title: String) -> XCUIElement {
        cells.matching(NSPredicate(format: "label BEGINSWITH %@", title + ",")).firstMatch
    }

    private func subtitle(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func test1Library() {
        continueAfterFailure = true
        launch()
        // Sizes have to come before the albums are read, which takes a while on a fresh simulator.
        for _ in 0..<5 where cells.firstMatch.label.contains("not read") { sleep(1) }
        shot("by-size")
        // Largest first by default, and every size read.
        XCTAssertTrue(cells.firstMatch.label.contains("MB"), "First cell: \(cells.firstMatch.label)")

        app.swipeUp(velocity: .fast)
        shot("scrolled")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        sleep(1)

        choose("Date", from: "Sort by")
        shot("by-date")
        choose("Length", from: "Sort by")
        choose("Length", from: "Group by")
        shot("by-length")
        XCTAssertTrue(cells.firstMatch.label.hasPrefix("Video"), "Longest first starts with: \(cells.firstMatch.label)")
        app.collectionViews.firstMatch.pinch(withScale: 0.5, velocity: -1)
        sleep(1)
        shot("pinched")
        app.collectionViews.firstMatch.pinch(withScale: 2, velocity: 1)
        sleep(1)

        cells.firstMatch.tap()
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(app.buttons["Info"].waitForExistence(timeout: 5), "The viewer did not open")
        sleep(3)
        shot("video")
        XCTAssertTrue(app.buttons["Pause"].exists, "The video is not playing")
        for _ in 0..<3 {
            app.swipeLeft()
            sleep(1)
        }
        shot("photo")
        app.pinch(withScale: 3, velocity: 2)
        sleep(1)
        shot("zoomed")
        app.pinch(withScale: 0.2, velocity: -2)
        sleep(1)
        app.buttons["Info"].tap()
        sleep(2)
        shot("info")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        sleep(1)
        if back.exists, back.isHittable { back.tap() }
        sleep(2)
        XCTAssertTrue(button(startingWith: "Sort by").isHittable, "The viewer did not close")
    }

    func test2Groups() {
        continueAfterFailure = true
        launch()
        choose("Size", from: "Sort by")
        choose("Category", from: "Group by")
        shot("by-category")
        let first = headers.firstMatch
        let firstCell = cells.firstMatch.label
        XCTAssertEqual(first.value as? String, "Shown")
        first.tap()
        sleep(1)
        shot("one-hidden")
        XCTAssertEqual(first.value as? String, "Hidden")
        XCTAssertNotEqual(cells.firstMatch.label, firstCell)

        // Hidden groups stay hidden after a relaunch.
        app.terminate()
        launch()
        sleep(1)
        XCTAssertEqual(headers.firstMatch.value as? String, "Hidden")
        shot("still-hidden")
        headers.firstMatch.tap()
        sleep(1)
        XCTAssertEqual(cells.firstMatch.label, firstCell)

        choose("Hide All Groups", from: "Group by")
        shot("all-hidden")
        XCTAssertEqual(cells.count, 0)
        XCTAssertTrue(headers.count >= 3, "\(headers.count) headers")
        XCTAssertTrue(headers.matching(NSPredicate(format: "label CONTAINS 'Panoramas'")).firstMatch.exists)
        choose("Show All Groups", from: "Group by")
        XCTAssertEqual(cells.firstMatch.label, firstCell)
        choose("Size", from: "Group by")
    }

    /// Every launch logs how many sizes it had to read. tools/smoke_test.sh checks that only the first
    /// one read any. This adds two launches with nothing changed, one of them right after a force quit.
    func test3SizesAreRemembered() {
        launch()
        XCTAssertFalse(cells.firstMatch.label.contains("not read"))
        app.terminate()
        launch()
        XCTAssertFalse(cells.firstMatch.label.contains("not read"))
        sleep(3)
    }

    func test4DeleteItem() {
        continueAfterFailure = true
        launch()
        choose("Videos", from: "Show")
        let before = cells.count
        let target = cells.element(boundBy: before - 1).label
        app.buttons["Select"].tap()
        cells.element(boundBy: before - 1).tap()
        shot("picked")
        app.buttons["Delete"].firstMatch.tap()
        allowDelete()
        sleep(4)
        shot("deleted")
        XCTAssertEqual(cells.count, before - 1)
        XCTAssertFalse(cells.allElementsBoundByIndex.contains { $0.label == target }, "\(target) is still there")
        choose("All", from: "Show")
    }

    /// tools/smoke_test.sh cannot make albums, so this one does.
    func test5Albums() {
        continueAfterFailure = true
        launch(["-MakeTestAlbums", "YES"])
        app.tabBars.buttons["Albums"].firstMatch.tap()
        XCTAssertTrue(album("Trip").waitForExistence(timeout: 15), "No albums")
        sleep(2)
        shot("albums")
        XCTAssertTrue(album("Videos").exists, "No automatic albums")

        album("Trip").tap()
        sleep(2)
        shot("album")
        XCTAssertEqual(cells.count, 6)
        cells.firstMatch.tap()
        XCTAssertTrue(app.buttons["Info"].waitForExistence(timeout: 5))
        sleep(1)
        shot("album-viewer")
        app.buttons["Back"].firstMatch.tap()
        sleep(2)
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)

        // Albums only. Their photos stay.
        app.tabBars.buttons["Library"].firstMatch.tap()
        sleep(1)
        let library = subtitle(containing: " items").label
        app.tabBars.buttons["Albums"].firstMatch.tap()
        app.buttons["Select"].firstMatch.tap()
        album("Party").tap()
        album("Empty").tap()
        shot("albums-picked")
        app.buttons["Delete"].firstMatch.tap()
        sleep(1)
        shot("albums-choices")
        app.buttons["Delete 2 Albums"].firstMatch.tap()
        allowDelete()
        sleep(4)
        shot("albums-deleted")
        XCTAssertFalse(album("Party").exists)
        XCTAssertFalse(album("Empty").exists)
        XCTAssertTrue(album("Trip").exists)
        app.tabBars.buttons["Library"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(subtitle(containing: " items").label, library, "Deleting albums must keep their items")

        // Album and items.
        app.tabBars.buttons["Albums"].firstMatch.tap()
        app.buttons["Select"].firstMatch.tap()
        album("Trip").tap()
        app.buttons["Delete"].firstMatch.tap()
        app.buttons["Delete 1 Album and 6 Items"].firstMatch.tap()
        sleep(1)
        shot("albums-warning")
        app.buttons["Delete 6 Items"].firstMatch.tap()
        // Once for the album and once for its photos.
        allowDelete()
        sleep(2)
        allowDelete()
        sleep(4)
        shot("album-and-items-deleted")
        XCTAssertFalse(album("Trip").exists)
        app.tabBars.buttons["Library"].firstMatch.tap()
        sleep(1)
        XCTAssertNotEqual(subtitle(containing: " items").label, library)
        shot("library-after")
    }
}
