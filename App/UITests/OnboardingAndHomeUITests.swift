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

    /// The card's button carries its label itself: no second button with
    /// the card's words sits under it (OwnerTourUITests checks that no two
    /// controls cover each other).
    func testTheLatestCardIsOneControl() {
        launch([])
        XCTAssertTrue(app.buttons["home.latest"].waitForExistence(timeout: 8))
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Latest memory"))
        XCTAssertEqual(cards.count, 1, "buttons: \(cards.allElementsBoundByIndex.map(\.label))")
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

    /// Fix round 1 (#354): under a cover Home lays out, measures and draws
    /// no page, even when the editor files its page in the background; the
    /// cover closed, Home draws the page it now leads with.
    func testHomeDrawsNoPageUnderTheEditor() {
        launch([])
        XCTAssertTrue(app.buttons["home.latest"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        addText("words under the cover")
        sleep(1)
        let bodies = counter("homePictureBodies", in: "canvas")
        let draws = counter("homePictureDraws", in: "canvas")
        XCTAssertGreaterThan(draws, 0, "Home drew its pictures before the cover")
        // The background pass files the page: Home's data changes under it.
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 8), "back in the editor")
        sleep(2)
        XCTAssertEqual(counter("homePictureBodies", in: "canvas"), bodies, "a Home picture ran under the cover")
        XCTAssertEqual(counter("homePictureDraws", in: "canvas"), draws, "Home drew a page under the cover")
        app.buttons["Home"].tap()
        let drawn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.counter("homePictureDraws", in: "home") > draws
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [drawn], timeout: 8), .completed, "Home draws its new latest page")
        XCTAssertTrue(app.buttons["home.latest"].label.contains("words under the cover"), app.buttons["home.latest"].label)
    }

    /// The hero keeps its two lines at the largest text size (#362 review
    /// F2): on the narrowest phone "beautifully made." wrapped to a third
    /// line and pushed the page down. Everything else scales by 1.25.
    func testTheHeroKeepsTwoLinesAtTheLargestTextSize() {
        for look in ["system", "forest"] {
            let normal = heroFrame(look: look, scale: nil)
            let largest = heroFrame(look: look, scale: "1.25")
            XCTAssertGreaterThan(normal.height, 40, look)
            XCTAssertLessThanOrEqual(largest.height, normal.height * 1.25 + 2,
                                     "\(look): the hero wrapped, \(normal.height) to \(largest.height) pt")
            XCTAssertLessThanOrEqual(largest.maxX, app.windows.firstMatch.frame.maxX - 15, "\(look): in the column")
        }
    }

    private func heroFrame(look: String, scale: String?) -> CGRect {
        var arguments = ["-miranote.settings.appearance", look]
        if let scale { arguments += ["-miranote.settings.textScale", "<real>\(scale)</real>"] }
        launch(arguments)
        let hero = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "beautifully made.")).firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 8), "the hero reads as one element")
        return hero.frame
    }

    /// The floating Start pill keeps clear of the screen's bottom edge: on a
    /// phone with no home indicator (the SE) it sat on the edge with its
    /// shadow cut off. Above a home indicator it stays where it was.
    func testStartKeepsClearOfTheBottomEdge() {
        launch([])
        let start = app.buttons["Start a memory"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        let gap = app.windows.firstMatch.frame.maxY - start.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, 16, "Start sits \(gap) pt above the bottom edge")
    }

    /// A first Save folds the page into its star over Home (#206), and Home
    /// draws no page while the star is on its way (`HomePicture.paused`):
    /// a picture drawn on the main thread mid-fold stalls the fold.
    /// `-STAR_SLOW 10` makes the fold 18 s long, so 2 s in it is surely
    /// still playing. A tap lands the star at once (#212), and Home then
    /// draws the page it now leads with.
    func testHomeDrawsNoPageWhileTheSavedPageFolds() {
        launch(["-STAR_SLOW", "10"])
        XCTAssertTrue(app.buttons["home.latest"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        addText("folded into the jar")
        sleep(1)
        let draws = counter("homePictureDraws", in: "canvas")
        XCTAssertGreaterThan(draws, 0, "Home drew its pictures before the editor")
        app.buttons["Save"].tap()
        waitUntil(8, "the fold plays") { self.state(of: "home")["starArriving"] as? Bool == true }
        sleep(2)
        let midFold = state(of: "home")
        XCTAssertEqual(midFold["starArriving"] as? Bool, true, "2 s into an 18 s fold, the star is on its way")
        XCTAssertEqual(midFold["homePictureDraws"] as? Int, draws, "Home drew a page under the fold")
        // The headline, which no button takes.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap()
        waitUntil(8, "the star landed and Home drew its new page") {
            let home = self.state(of: "home")
            return home["starArriving"] as? Bool == false && (home["homePictureDraws"] as? Int ?? 0) > draws
        }
        let latest = app.buttons["home.latest"].label
        XCTAssertTrue(latest.contains("folded into the jar"), latest)
    }

    /// Fix round 1 (#354): the jar dressing its stars runs no page picture
    /// on Home again.
    func testTheJarRunsNoPagePictureAgain() {
        launch(["-JAR_STARS", "300"])
        XCTAssertTrue(app.buttons["home.latest"].waitForExistence(timeout: 8))
        sleep(2)
        let bodies = counter("homePictureBodies", in: "home")
        let bakes = counter("turnBakes", in: "home")
        sleep(3)
        XCTAssertEqual(counter("homePictureBodies", in: "home"), bodies, "a Home picture ran again")
        XCTAssertGreaterThan(counter("turnBakes", in: "home"), bakes, "the jar dressed stars meanwhile")
    }

    /// Fix round 1 (#354): today's date is its own element, not part of
    /// the latest card's button.
    func testTodaysDateIsItsOwnElement() {
        launch([])
        let latest = app.buttons["home.latest"]
        XCTAssertTrue(latest.waitForExistence(timeout: 8))
        let today = app.staticTexts["home.today"]
        XCTAssertTrue(today.exists, "the date reads on its own")
        XCTAssertFalse(latest.label.contains(today.label), latest.label)
        XCTAssertFalse(latest.staticTexts["home.today"].exists, "the date is not inside the card")
    }

    private func addText(_ text: String) {
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text)
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    /// A count from the scene's debug probe; -1 while it does not read.
    private func counter(_ name: String, in scene: String) -> Int {
        state(of: scene)[name] as? Int ?? -1
    }

    private func state(of scene: String) -> [String: Any] {
        let probes = app.descendants(matching: .any).matching(identifier: "debug.state").allElementsBoundByIndex
        for probe in probes {
            guard let data = probe.label.data(using: .utf8),
                  let found = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  found["scene"] as? String == scene else { continue }
            return found
        }
        return [:]
    }

    private func waitUntil(_ timeout: TimeInterval, _ message: String, _ condition: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: timeout), .completed, message)
    }
}
