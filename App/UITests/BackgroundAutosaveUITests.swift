import XCTest

/// The editor files the canvas when the app goes to the background, so an
/// app death cannot eat it. A canvas emptied after that filing takes it
/// back (#282): a new page leaves no page
/// (MiraNoteUITests.testACanvasEmptiedAfterBackgroundingFilesNothing), and
/// a page the journal held goes back as it was opened. The Voice take
/// that leaving puts on the page: RecorderAndDeleteUITests.
final class BackgroundAutosaveUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITEST"]
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // A saved page the journal held, written on before the hop and
    // emptied after it, goes back as it was opened, as with no hop: its
    // reading view and cover show it without the new words, still saved,
    // and the star jar is as it was.
    func testASavedPageEmptiedAfterTheBackgroundGoesBackAsOpened() {
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 8))
        let stars = jar.label
        app.buttons["collection.Daily Log"].tap()
        let cover = app.buttons["note.Slow morning, good coffee"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertNotEqual(cover.value as? String, "Draft", "seeded pages are saved")
        cover.tap()
        app.buttons["reading.edit"].tap()
        addTextBlock("and a second cup")
        leaveAndComeBack()
        deleteBlock("and a second cup")
        deleteBlock("Slow morning, good coffee")

        app.buttons["Home"].tap()
        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "back on the page's reading view")
        XCTAssertTrue(app.staticTexts["Slow morning, good coffee"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["and a second cup"].exists, "the reading view shows the page as opened")
        back.tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertNotEqual(cover.value as? String, "Draft", "still saved")
        app.buttons.matching(NSPredicate(format: "label == 'Home'")).firstMatch.tap()
        XCTAssertTrue(jar.waitForExistence(timeout: 5))
        XCTAssertEqual(jar.label, stars)
    }

    // A page the journal held -- a draft, as the autosave files a new
    // page -- emptied after the background pass and left, stays: only a
    // page the editor made is taken off the shelf.
    func testAJournalPageEmptiedAfterTheBackgroundStays() {
        app.buttons["Start a memory"].tap()
        addTextBlock("a draft to come back to")
        app.buttons["Home"].tap()
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        log.tap()
        let cover = app.buttons["note.a draft to come back to"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        cover.tap()
        app.buttons["reading.edit"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        leaveAndComeBack()
        deleteBlock("a draft to come back to")

        app.buttons["Home"].tap()
        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "back on the page's reading view")
        back.tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 5), "the page is still in the journal")
        XCTAssertEqual(cover.value as? String, "Draft")
    }

    // Emptied after the background pass filed it, a canvas the app leaves
    // again takes that filing back there and then: killed while away, the
    // app comes back with no page holding the deleted words. Its pages are
    // on disk (`-UITEST-FILE-STORE`) to outlive the kill.
    func testACanvasEmptiedThenBackgroundedAgainLeavesNoPage() {
        relaunch(["-UITEST-FILE-STORE"])
        app.buttons["Start a memory"].tap()
        addTextBlock("background saves these words")
        leaveAndComeBack()
        deleteBlock("background saves these words")

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        relaunch(["-UITEST-FILE-STORE", "-KEEP_SETTINGS"])
        XCTAssertEqual(dailyLogPages(), 2, "Daily Log keeps only its seeded pages")
        XCTAssertFalse(app.buttons["note.background saves these words"].exists, "the deleted words came back")
    }

    // What the background pass is for: a canvas left with its words and
    // killed while away comes back as a page in Daily Log, a draft. The
    // guard testBackgroundingFilesTheCanvas was for the plain canvas
    // before #282 turned it into the emptied-canvas test.
    func testACanvasBackgroundedThenKilledIsFiled() {
        relaunch(["-UITEST-FILE-STORE"])
        app.buttons["Start a memory"].tap()
        addTextBlock("background saves these words")

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        relaunch(["-UITEST-FILE-STORE", "-KEEP_SETTINGS"])
        XCTAssertEqual(dailyLogPages(), 3, "the seeded pages and the canvas")
        let cover = app.buttons["note.background saves these words"]
        XCTAssertTrue(cover.exists, "the background pass filed the canvas")
        XCTAssertEqual(cover.value as? String, "Draft")
    }

    private func relaunch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
    }

    private func addTextBlock(_ text: String) {
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text)
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    /// The device's Home button, then back: the background pass has run.
    private func leaveAndComeBack() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 8), "back in the editor")
    }

    /// Deletes the text block `words` from its long-press menu. A page
    /// opened from Reading has its words there too, under the editor: the
    /// canvas's block is the one a finger can reach.
    private func deleteBlock(_ words: String) {
        let matches = app.staticTexts.matching(NSPredicate(format: "label == %@", words))
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 5))
        guard let block = matches.allElementsBoundByIndex.last(where: \.isHittable) else {
            return XCTFail("no hittable \"\(words)\": \(matches.debugDescription)")
        }
        block.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: 300)).tap()
        block.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["toast.undo"].waitForExistence(timeout: 5))
    }

    /// From Home: the covers in Daily Log.
    private func dailyLogPages() -> Int {
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 8))
        log.tap()
        let filed = NSPredicate(format: "identifier BEGINSWITH 'note.' AND identifier != 'note.add'")
        let covers = app.buttons.matching(filed)
        XCTAssertTrue(covers.firstMatch.waitForExistence(timeout: 5))
        return covers.count
    }
}
