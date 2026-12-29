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

    func testWalkthrough() {
        continueAfterFailure = true
        app.launch()
        let allow = springboard.buttons["Allow Full Access"]
        if allow.waitForExistence(timeout: 15) { allow.tap() }

        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20), "The grid is empty")
        sleep(3)
        shot("by-size")
        // Largest first by default, and every size read.
        XCTAssertTrue(cells.firstMatch.label.contains("MB"), "First cell: \(cells.firstMatch.label)")
        XCTAssertFalse(cells.firstMatch.label.contains("not read"))

        app.swipeUp(velocity: .fast)
        shot("scrolled")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)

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
        let back = app.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "The viewer did not open")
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
        app.buttons["Info"].tap()
        sleep(2)
        shot("info")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        sleep(1)
        if back.exists, back.isHittable { back.tap() }
        sleep(2)
        shot("closed")
        XCTAssertTrue(button(startingWith: "Sort by").isHittable, "The viewer did not close")

        // Deleting removes exactly the picked item.
        choose("Videos", from: "Show")
        let before = cells.count
        let target = cells.element(boundBy: before - 1).label
        app.buttons["Select"].tap()
        cells.element(boundBy: before - 1).tap()
        shot("picked")
        app.buttons["Delete"].firstMatch.tap()
        let confirm = springboard.buttons["Delete"].firstMatch
        if confirm.waitForExistence(timeout: 8) {
            shot("confirm")
            confirm.tap()
        } else {
            shot("no-confirm")
            XCTFail("iOS did not ask before deleting")
        }
        sleep(4)
        shot("deleted")
        XCTAssertEqual(cells.count, before - 1)
        XCTAssertFalse(cells.allElementsBoundByIndex.contains { $0.label == target }, "\(target) is still there")
    }
}
