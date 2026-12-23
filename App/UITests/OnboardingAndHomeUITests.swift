import XCTest

/// Handoff screens 01 and 03: Home leads with Start, and the first blank
/// page introduces the five tools once.
final class OnboardingAndHomeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func tearDownWithError() throws {
        app = nil
    }

    private func launch(_ arguments: [String]) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
    }

    /// Home K (ios #354): Start floats at the foot of the screen, below the
    /// ask bar; a tile reads its name, with its page count as the value.
    func testHomeFloatsStartBelowTheSearch() {
        launch([])
        let start = app.buttons["Start a memory"]
        let search = app.homeAsk
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(search.exists)
        XCTAssertGreaterThan(start.frame.minY, search.frame.maxY, "Start floats below the search pill")
        XCTAssertGreaterThanOrEqual(start.frame.height, 56, "a large Start pill")
        let dailyLog = app.buttons["collection.Daily Log"]
        XCTAssertEqual(dailyLog.label, "Daily Log")
        XCTAssertEqual(dailyLog.value as? String, "2 pages")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "home"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The latest-memory card is one button that opens its page (ios #354).
    func testTheLatestCardOpensItsPage() {
        launch([])
        let latest = app.buttons["home.latest"]
        XCTAssertTrue(latest.waitForExistence(timeout: 8))
        XCTAssertTrue(latest.label.hasPrefix("Latest memory, "), latest.label)
        latest.tap()
        XCTAssertTrue(app.buttons["reading.share"].waitForExistence(timeout: 5), "the page opened")
    }

    func testToolsOnboardingLeadsToTheBackgroundTool() {
        launch(["-HINT", "editor-tools"])
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(intro.waitForExistence(timeout: 5), "a first blank page introduces the tools")
        XCTAssertTrue(app.staticTexts["Create your way"].exists)
        XCTAssertTrue(app.staticTexts["Tap an icon to switch tools"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "tools onboarding"
        shot.lifetime = .keepAlways
        add(shot)

        app.buttons["onboarding.background"].tap()
        waitUntilGone(intro)
        XCTAssertTrue(app.descendants(matching: .any)["background.row.tools"].waitForExistence(timeout: 5),
                      "the handoff flow goes on to the Background tool")
    }

    func testNextAlsoGoesOnToBackground() {
        launch(["-HINT", "editor-tools"])
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(intro.waitForExistence(timeout: 5))
        app.buttons["Next"].tap()
        waitUntilGone(intro)
        XCTAssertTrue(app.descendants(matching: .any)["background.row.tools"].waitForExistence(timeout: 5))
    }

    func testBackJustCloses() {
        launch(["-HINT", "editor-tools"])
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(intro.waitForExistence(timeout: 5))
        app.buttons["Back"].tap()
        waitUntilGone(intro)
        XCTAssertFalse(app.descendants(matching: .any)["background.row.tools"].exists)
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5), "on the blank canvas")
    }

    // The introduction is a screen of its own: no tool bar acts while it is
    // up, and a tap where the tool bar will be does nothing.
    func testNoToolActsWhileTheIntroIsUp() {
        launch(["-HINT", "editor-tools"])
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(intro.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["mode.text"].exists, "no tool bar under the introduction")
        let toolBar = CGVector(dx: intro.frame.midX, dy: intro.frame.maxY + 40)
        app.coordinate(withNormalizedOffset: .zero).withOffset(toolBar).tap()
        sleep(1)
        XCTAssertTrue(intro.exists, "the introduction stays until it is answered")
        XCTAssertFalse(app.descendants(matching: .any)["canvas.textEditor"].exists)
    }

    // Tapping a tool's row (or its icon) graduates the introduction and
    // opens that tool -- the Text row drops a block to type into.
    func testTappingAToolRowOpensThatTool() {
        launch(["-HINT", "editor-tools"])
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(intro.waitForExistence(timeout: 5))
        app.buttons["onboarding.tool.text"].tap()
        waitUntilGone(intro)
        XCTAssertTrue(app.descendants(matching: .any)["canvas.textEditor"].waitForExistence(timeout: 5),
                      "the Text tool opened")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the new block took focus")
    }

    /// The card by id, whatever element type its modal trait gives it.
    private var intro: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "onboarding.tools").firstMatch
    }

    private func waitUntilGone(_ element: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 3), .completed)
    }

    func testOtherUITestLaunchesNeverSeeIt() {
        launch([])
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        XCTAssertFalse(intro.exists)
    }
}
