import XCTest

/// The repeat plan on the debug page (spec H4, J6), on the synthetic library
/// (`-UITEST-TRIGGER`, fake AI): with `-TRIGGER-REPEAT-PLAN` the themes are
/// found and the nights planned again, so the rotation shows. Nothing has
/// been delivered, so the first three nights are life pushes and the fourth
/// is the repeat turn; with every second push a repeat, the two themes of
/// the library fill the second and fourth nights.
///
/// `TRIGGER_SHOTS=<dir>` (TEST_RUNNER_TRIGGER_SHOTS for xcodebuild) saves
/// screenshots there.
final class PhotoTriggerRepeatPlanUITests: XCTestCase {
    private var app: XCUIApplication!
    private var shotDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        shotDirectory = ProcessInfo.processInfo.environment["TRIGGER_SHOTS"].map { URL(fileURLWithPath: $0) }
        app = XCUIApplication()
    }

    // MARK: J6 -- one repeat push in four

    func testScheduledListShowsOneRepeatInFour() {
        openDebugPage()
        let modes = waitForModes { $0.contains(true) }
        XCTAssertEqual(modes.count, 7)
        XCTAssertEqual(modes, [false, false, false, true, false, false, false],
                       "three life pushes, then the repeat turn")
        let repeatRow = pushRows().element(boundBy: 3)
        XCTAssertTrue(repeatRow.label.contains("Repeat theme push"), repeatRow.label)
        XCTAssertTrue(repeatRow.label.contains("Score "), repeatRow.label)
        XCTAssertTrue(pushRows().element(boundBy: 0).label.contains("Life push"))

        let section = app.buttons["debug.section.repeat"]
        scrollTo(section)
        XCTAssertTrue(section.exists)
        let next = app.staticTexts["debug.repeat.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 4))
        XCTAssertEqual(next.label, "Next repeat turn: night 4")
        shot("repeat-section")
    }

    // MARK: H4 -- the numbers re-plan

    func testTuningChangeReplans() {
        openDebugPage()
        _ = waitForModes { $0.contains(true) }
        let link = app.buttons["debug.repeat.tuning"]
        scrollTo(link)
        link.tap()
        XCTAssertTrue(app.descendants(matching: .any)["tuning.screen"].firstMatch.waitForExistence(timeout: 4))
        let rotation = app.steppers["tuning.rotationN"]
        XCTAssertTrue(rotation.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["tuning.rotationN-Decrement"].label
            .hasPrefix("One repeat theme after every 3 life pushes"))
        let decrement = app.buttons["tuning.rotationN-Decrement"]
        decrement.tap()
        decrement.tap()
        XCTAssertTrue(decrement.label.hasPrefix("One repeat theme after every 1 life pushes"), decrement.label)
        XCTAssertTrue(app.buttons["tuning.reset"].isEnabled)
        shot("repeat-tuning")

        app.navigationBars.buttons.firstMatch.tap()
        // One life push, then a repeat turn, again and again while themes last.
        let modes = waitForModes { Array($0.prefix(4)) == [false, true, false, true] }
        XCTAssertEqual(Array(modes.prefix(4)), [false, true, false, true], "every second push is a repeat")

        // Back to the standard numbers: one in four again.
        let again = app.buttons["debug.repeat.tuning"]
        scrollTo(again)
        again.tap()
        app.buttons["tuning.reset"].tap()
        XCTAssertTrue(app.buttons["tuning.rotationN-Decrement"].label
            .hasPrefix("One repeat theme after every 3 life pushes"))
        app.navigationBars.buttons.firstMatch.tap()
        let back = waitForModes { $0 == [false, false, false, true, false, false, false] }
        XCTAssertEqual(back, [false, false, false, true, false, false, false])
    }

    // MARK: Helpers

    private func openDebugPage() {
        app.launchArguments = ["-UITEST", "-UITEST-TRIGGER", "-TRIGGER-FAKE-AI", "-TRIGGER-MANY-GROUPS",
                               "-TRIGGER-REPEAT-PLAN"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        let details = app.buttons["trigger.allDetails"]
        scrollTo(details)
        details.tap()
        XCTAssertTrue(app.descendants(matching: .any)["debug.screen"].firstMatch.waitForExistence(timeout: 6))
    }

    private func pushRows() -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'debug.push.'"))
    }

    /// Is each night's push a repeat theme's, night by night, once `done`
    /// holds (pulling the page down to refresh while it waits).
    private func waitForModes(_ done: ([Bool]) -> Bool) -> [Bool] {
        let deadline = Date().addingTimeInterval(60)
        var modes = currentModes()
        while !done(modes), Date() < deadline {
            app.swipeDown()
            Thread.sleep(forTimeInterval: 1)
            modes = currentModes()
        }
        return modes
    }

    private func currentModes() -> [Bool] {
        let rows = pushRows()
        return (0..<rows.count).map { rows.element(boundBy: $0).label.contains("Repeat theme push") }
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let directory = shotDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(name).png"))
    }
}
