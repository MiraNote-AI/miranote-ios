import XCTest

/// ios #166: words Mira writes (her add_text, scripted by -UITEST's chat)
/// land on the page behind a receipt whose Revert takes them away. The
/// screenshots (SHOTS_DIR) show a title, words under the photo and words
/// where the Text tool puts a new block, in System and Forest, light and
/// dark.
final class MiraAddTextUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.appearance = .light
        app = nil
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func settle(_ seconds: TimeInterval = 0.8) {
        _ = XCTWaiter().wait(for: [XCTestExpectation()], timeout: seconds)
    }

    private func launch(forest: Bool = false) {
        app.launchArguments = ["-UITEST"]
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

    /// One library photo, the page's only one (p1).
    private func addPhoto() {
        app.buttons["mode.image"].tap()
        let library = app.buttons["image.library.open"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        let cell = any("image.library.photo.0")
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()
        app.buttons["image.composer.add"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5), "Add closes the Image tool")
        settle()
    }

    private var photo: XCUIElement { any("element.image") }

    /// Words, the photo, and a time note under it. Done leaves the note
    /// selected, and a selected block's composer refines it in place, so a
    /// tap on the empty page under it lets go: the composer then asks Mira.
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

    private func words(_ prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func waitForReceipt(_ changed: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts[changed].waitForExistence(timeout: 8), "the receipt: \(changed)",
                      file: file, line: line)
        XCTAssertTrue(app.buttons["mira.revert"].exists, "with Revert", file: file, line: line)
    }

    private func revert(_ landed: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["mira.revert"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: landed)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "Revert takes the words away",
                       file: file, line: line)
        settle()
    }

    func testWordsUnderThePhotoLandUnderItAndRevertTakesThemAway() {
        launch()
        buildPage()
        let note = words("Saturday, 7am")
        XCTAssertTrue(note.exists)
        let noteBefore = note.frame
        let photoFrame = photo.frame

        app.askMira("add some text under the photo")
        waitForReceipt("Added a few words.")
        XCTAssertTrue(app.staticTexts["Moved things below down to make room."].exists, "the note made room")
        let landed = words("Mist over the water")
        XCTAssertTrue(landed.waitForExistence(timeout: 5), "the words are on the page")
        XCTAssertGreaterThanOrEqual(landed.frame.minY, photoFrame.maxY, "under the photo")
        XCTAssertEqual(landed.frame.midX, photoFrame.midX, accuracy: 30, "centred on it")
        XCTAssertGreaterThan(note.frame.minY, noteBefore.minY, "the note slid down")
        XCTAssertGreaterThanOrEqual(note.frame.minY, landed.frame.maxY, "clear of the words")

        revert(landed)
        XCTAssertEqual(note.frame.minY, noteBefore.minY, accuracy: 1, "and the note back where it was")
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    func testShots() {
        for dark in [false, true] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            for forest in [false, true] {
                let suffix = (forest ? "forest" : "system") + (dark ? "-dark" : "-light")
                launch(forest: forest)
                buildPage()

                app.askMira("add a title")
                waitForReceipt("Added a title.")
                let title = words("Morning on the lake")
                XCTAssertTrue(title.waitForExistence(timeout: 5))
                shot("title-\(suffix)")
                revert(title)

                app.askMira("add some text under the photo")
                waitForReceipt("Added a few words.")
                let caption = words("Mist over the water")
                XCTAssertTrue(caption.waitForExistence(timeout: 5))
                scrollPageUp()
                shot("below-photo-\(suffix)")
                revert(caption)

                app.askMira("put a short poem here")
                waitForReceipt("Added a few words.")
                let poem = words("Still water")
                XCTAssertTrue(poem.waitForExistence(timeout: 5))
                scrollPageUp()
                shot("default-\(suffix)")
                revert(poem)
                app.terminate()
            }
        }
    }

    /// The canvas does not scroll to Mira's words, and the receipt card
    /// covers the page's foot: scrolled up (from the empty right margin),
    /// words landed low on the page show above the card.
    private func scrollPageUp() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -300)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        settle()
    }

    private func shot(_ name: String) {
        settle(1.2)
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
