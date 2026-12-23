import XCTest

/// ios #358: Mira's new words (her add_text, scripted by -UITEST's chat)
/// come into view once they land: the page scrolls them between the card's
/// top and her result sheet, and holds still when they already show. The
/// page is the add_text tests' own -- words, a photo, a note under it --
/// which with the page at its top ends at the card's foot: the Text tool's
/// spot is below the fold, and words under the photo land under the sheet.
/// The screenshots (SHOTS_DIR) show each landing as the page left it.
final class MiraWordsRevealUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.appearance = .light
        app = nil
    }

    // MARK: The landings

    func testWordsWhereTheTextToolWouldComeIntoViewAboveTheSheet() {
        launch()
        buildPage()
        scrollPage(by: 600)
        app.askMira("put a short poem here")
        let poem = landed("Still water", receipt: "Added a few words.")
        shot("reveal-default-system-light")
        assertClear(poem)
    }

    func testWordsUnderThePhotoNearTheFootComeIntoViewAboveTheSheet() {
        launch()
        buildPage()
        scrollPage(by: 600)
        app.askMira("add some text under the photo")
        let caption = landed("Mist over the water", receipt: "Added a few words.")
        shot("reveal-below-system-light")
        assertClear(caption)
    }

    func testATitleOnTopScrollsThePageUpToIt() {
        launch()
        buildPage()
        scrollPage(by: -600)
        // The title lands above these words' top, so it lands out of view.
        XCTAssertLessThan(words("A morning by the lake").frame.minY, top, "scrolled down past the page's top")
        app.askMira("add a title")
        let title = landed("Morning on the lake", receipt: "Added a title.")
        shot("reveal-title-system-light")
        assertClear(title)
    }

    /// With Reduce Motion the page still brings the words in, at once.
    func testWithReduceMotionTheWordsStillComeIntoView() {
        launch(reduceMotion: true)
        buildPage()
        scrollPage(by: 600)
        app.askMira("add some text under the photo")
        assertClear(landed("Mist over the water", receipt: "Added a few words."))
    }

    /// Scrolled to its end, the page shows the photo high in the card: the
    /// words under it land in the clear. Only what is below them slides,
    /// so the photo stays put unless the page scrolls.
    func testWordsAlreadyInViewLeaveThePageWhereItIs() {
        launch()
        buildPage()
        scrollPage(by: -600)
        let photo = any("element.image")
        let before = photo.frame.minY
        app.askMira("add some text under the photo")
        let caption = landed("Mist over the water", receipt: "Added a few words.")
        assertClear(caption)
        XCTAssertEqual(photo.frame.minY, before, accuracy: 1, "the page held still")
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    func testShots() {
        for (dark, forest) in [(false, false), (true, true)] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            let suffix = (forest ? "forest" : "system") + (dark ? "-dark" : "-light")
            launch(forest: forest)
            buildPage()
            scrollPage(by: 600)
            for (ask, prefix, name) in [("put a short poem here", "Still water", "default"),
                                        ("add some text under the photo", "Mist over the water", "below")] {
                app.askMira(ask)
                let words = landed(prefix, receipt: "Added a few words.")
                shot("reveal-\(name)-\(suffix)")
                revert(words)
                scrollPage(by: 600)
            }
            scrollPage(by: -600)
            app.askMira("add a title")
            _ = landed("Morning on the lake", receipt: "Added a title.")
            shot("reveal-title-\(suffix)")
            app.terminate()
        }
    }

    // MARK: Helpers

    /// The words Mira wrote, once her sheet is up and the reveal's wait and
    /// scroll (350 + 250 ms) are over.
    private func landed(_ prefix: String, receipt: String,
                        file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(app.staticTexts[receipt].waitForExistence(timeout: 8), "the sheet: \(receipt)",
                      file: file, line: line)
        let landed = words(prefix)
        XCTAssertTrue(landed.waitForExistence(timeout: 5), "the words are on the page", file: file, line: line)
        settle(1.2)
        return landed
    }

    /// Wholly between the card's top (under the header) and the sheet's.
    private func assertClear(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let frame = element.frame
        XCTAssertGreaterThanOrEqual(frame.minY, top, "below the card's top: \(frame)", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, sheetTop, "above the sheet: \(frame)", file: file, line: line)
    }

    /// The header's foot: the card starts under it.
    private var top: CGFloat { app.buttons["nav.leading"].frame.maxY }

    /// The sheet's top edge: its title sits 13 inside it.
    private var sheetTop: CGFloat { any("mira.receipt").frame.minY - 13 }

    /// Drags the page from its empty right margin: positive shows what is
    /// above, negative what is below.
    private func scrollPage(by distance: CGFloat) {
        for _ in 0..<2 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: distance > 0 ? 0.3 : 0.7))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance / 2)),
                        withVelocity: .fast, thenHoldForDuration: 0.1)
        }
        settle()
    }

    private func revert(_ landed: XCUIElement) {
        app.buttons["mira.revert"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: landed)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "Revert takes the words away")
        settle()
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func words(_ prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func settle(_ seconds: TimeInterval = 0.8) {
        _ = XCTWaiter().wait(for: [XCTestExpectation()], timeout: seconds)
    }

    private func launch(forest: Bool = false, reduceMotion: Bool = false) {
        app.launchArguments = ["-UITEST"] + (reduceMotion ? ["-REDUCE_MOTION"] : [])
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        if forest {
            app.buttons["home.settings"].tap()
            app.buttons["settings.appearance"].tap()
            app.buttons["appearance.forest"].tap()
            app.buttons["settings.back"].tap()
            app.buttons["settings.back"].tap()
            XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
        }
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
    }

    private func addWords(_ words: String) {
        app.buttons["mode.text"].tap()
        let field = any("canvas.textEditor")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        settle()
    }

    private func addPhoto() {
        app.buttons["mode.image"].tap()
        let library = app.buttons["image.library.open"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        let cell = any("image.library.photo.0")
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()
        app.buttons["image.composer.add"].tap()
        app.skipPhotoEditing()
        XCTAssertTrue(any("element.image").waitForExistence(timeout: 8))
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5), "Add closes the Image tool")
        settle()
    }

    /// As MiraAddTextUITests builds it; the tap under the note lets go of
    /// it (a selected element holds the page still).
    private func buildPage() {
        addWords("A morning by the lake")
        addPhoto()
        addWords("Saturday, 7am")
        let note = words("Saturday, 7am").frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: note.midX, dy: note.maxY + 50)).tap()
        settle()
        XCTAssertEqual(app.miraComposer.label, "Ask Mira anything", "nothing selected")
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory)
                .appendingPathComponent("\(name).png"))
        }
    }
}
