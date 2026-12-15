import XCTest

/// ios #320 (IOS-5) on the in-memory server: "Share to..." copies a saved
/// journal page into a shared collection, where it shows at once
/// "Uploading" and then as done, or says why the server refused it; the
/// original's reader says "Shared in Lisbon" and, once edited and saved,
/// "Update?"; deleting the original asks about the copy (Keep it there is
/// the default), and restoring it from the bin shares nothing again; a
/// page over the limits is not copied. Without the engine nothing changes.
final class SharedAddPageUITests: XCTestCase {
    private var app: XCUIApplication!
    private let page = "Lunch by the river"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Adding and uploading

    func testAnAddedPageShowsUploadingThenDone() {
        launch(["-SHARED-SEED", "-SHARED-UPLOAD-SLOW"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")

        let card = copyCard()
        expectValue(card, contains: "Uploading")
        XCTAssertEqual(any("shared.collection.screen").exists, true, "the collection opens at once")
        expectValue(card, lacks: "Uploading", timeout: 30)
        XCTAssertEqual(card.value as? String, "You")
    }

    func testARefusedUploadSaysWhy() {
        launch(["-SHARED-SEED", "-SHARED-UPLOAD-REFUSED"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")

        let card = copyCard()
        expectValue(card, contains: "Couldn't upload")
        any("shared.page.failure").tap()
        XCTAssertTrue(app.alerts["Shared storage is full"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].firstMatch.tap()
    }

    func testAPageOverTheLimitsSaysSoAndIsNotCopied() {
        launch(["-SHARED-SEED", "-SHARED-MAX-ELEMENTS", "2"])
        openDailyLog()
        app.buttons["note.\(page)"].press(forDuration: 1.2)
        menuItem("Share to...").tap()
        let problem = any("shareTo.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(problem.label, "This page is too big to share.")
        XCTAssertFalse(any("shareTo.Lisbon").exists, "nothing to pick")
        XCTAssertFalse(any("shareTo.new").exists)
    }

    // MARK: The original

    func testTheOriginalSaysSharedInAndUpdateSendsItsEdit() {
        launch(["-SHARED-SEED"])
        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(any("reading.sharedIn").exists, "not shared yet")

        app.buttons["reading.shareTo"].tap()
        any("shareTo.Lisbon").tap()
        XCTAssertTrue(copyCard().exists)
        any("shared.back").tap()

        let sharedIn = any("reading.sharedIn")
        XCTAssertTrue(sharedIn.waitForExistence(timeout: 5))
        XCTAssertEqual(sharedIn.label, "Shared in Lisbon")
        XCTAssertFalse(app.buttons["reading.update"].exists, "nothing changed since the copy")

        app.buttons["reading.edit"].tap()
        addTextBlock("and a second coffee")
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let update = app.buttons["reading.update"]
        XCTAssertTrue(update.waitForExistence(timeout: 10), "saved after the copy")
        XCTAssertEqual(update.label, "Update?")

        update.tap()
        let alert = app.alerts["Update the copy in Lisbon?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Update"].firstMatch.tap()
        XCTAssertTrue(update.waitForNonExistence(timeout: 10))
        XCTAssertEqual(sharedIn.label, "Shared in Lisbon")

        // The copy in Lisbon has the edit; it still says when it was added.
        app.buttons["reading.back"].tap()
        backToHome()
        openLisbon()
        copyCard().tap()
        XCTAssertTrue(app.staticTexts["and a second coffee"].waitForExistence(timeout: 5))
        XCTAssertTrue(any("reading.byline").label.hasPrefix("Added by you, "), any("reading.byline").label)
    }

    func testDeletingTheOriginalKeepsTheCopyByDefaultAndRestoringSharesNothing() {
        launch(["-SHARED-SEED"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")
        XCTAssertTrue(copyCard().exists)
        any("shared.back").tap()

        deleteFromGrid()
        let question = app.alerts["This page is also in Lisbon. Remove it there too?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons["Keep it there"].firstMatch.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))

        backToHome()
        openLisbon()
        XCTAssertTrue(copyCard().exists, "kept there")
        any("shared.back").tap()
        restoreFromBin()

        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertEqual(any("reading.sharedIn").label, "Shared in Lisbon", "the copy it kept")
        app.buttons["reading.back"].tap()
        backToHome()
        openLisbon()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "shared.page.\(page)").count, 1,
                       "restoring copied nothing again")
    }

    func testRemoveThereTooDeletesTheCopyAndRestoringSharesNothing() {
        launch(["-SHARED-SEED"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")
        XCTAssertTrue(copyCard().exists)
        any("shared.back").tap()

        deleteFromGrid()
        let question = app.alerts["This page is also in Lisbon. Remove it there too?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons["Remove there too"].firstMatch.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))

        backToHome()
        openLisbon()
        XCTAssertTrue(app.staticTexts["No pages here yet."].waitForExistence(timeout: 5))
        any("shared.back").tap()
        restoreFromBin()

        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(any("reading.sharedIn").exists, "no copy left, none made")
        app.buttons["reading.back"].tap()
        backToHome()
        openLisbon()
        XCTAssertTrue(app.staticTexts["No pages here yet."].waitForExistence(timeout: 5))
    }

    // MARK: "+" in a shared collection

    func testPlusInASharedCollectionSavesANewPageThereNotInTheJournal() {
        launch(["-SHARED-SEED"])
        openLisbon()
        app.buttons["shared.add"].tap()
        addTextBlock("Tiles on every wall")
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()

        let card = any("shared.page.Tiles on every wall")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "saved in Lisbon")
        expectValue(card, lacks: "Uploading", timeout: 20)
        XCTAssertEqual(card.value as? String, "You")
        any("shared.back").tap()
        openDailyLog()
        XCTAssertFalse(app.buttons["note.Tiles on every wall"].exists, "the journal keeps nothing of it")
    }

    func testAViewerHasNoPlus() {
        launch(["-SHARED-SEED", "-SHARED-SEED-ROLE", "viewer"])
        openLisbon()
        XCTAssertFalse(app.buttons["shared.add"].exists)
    }

    // MARK: Beta builds

    func testWithoutTheEngineDeletingAsksNothingAndTheReaderIsAsBefore() {
        launch(["-NO-ACCOUNTS"])
        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(any("reading.sharedIn").exists)
        XCTAssertFalse(app.buttons["reading.shareTo"].exists)
        app.buttons["reading.back"].tap()

        deleteFromGrid()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "no question without sharing")
        XCTAssertFalse(app.buttons["note.\(page)"].exists, "in the bin, as before")
    }

    // MARK: Screenshots (design review)

    func testShots() {
        for forest in [false, true] {
            let suffix = forest ? "forest" : "system"
            launch(["-SHARED-SEED", "-SHARED-UPLOAD-SLOW"])
            if forest { chooseForest() }
            openDailyLog()
            shareFromGrid(to: "Lisbon")
            expectValue(copyCard(), contains: "Uploading")
            shot("uploading-\(suffix)")
            any("shared.back").tap()
            app.buttons["note.\(page)"].tap()
            app.buttons["reading.edit"].tap()
            addTextBlock("and a second coffee")
            app.buttons["Save"].tap()
            XCTAssertTrue(app.buttons["reading.update"].waitForExistence(timeout: 10))
            shot("shared-in-update-\(suffix)")
            app.buttons["reading.back"].tap()
            deleteFromGrid()
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
            shot("delete-question-\(suffix)")
            app.terminate()

            launch(["-SHARED-SEED", "-SHARED-UPLOAD-REFUSED"])
            if forest { chooseForest() }
            openDailyLog()
            shareFromGrid(to: "Lisbon")
            expectValue(copyCard(), contains: "Couldn't upload")
            shot("failed-\(suffix)")
            app.terminate()

            launch(["-SHARED-SEED", "-SHARED-MAX-ELEMENTS", "2"])
            if forest { chooseForest() }
            openDailyLog()
            app.buttons["note.\(page)"].press(forDuration: 1.2)
            menuItem("Share to...").tap()
            XCTAssertTrue(any("shareTo.problem").waitForExistence(timeout: 5))
            shot("too-big-\(suffix)")
            app.terminate()
        }
    }
}

// MARK: - Helpers

private extension SharedAddPageUITests {
    func launch(_ arguments: [String]) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Scrolls Home until `element` can be tapped (its grid is lazy).
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<6 {
            if element.waitForExistence(timeout: 2), element.isHittable { return }
            app.swipeUp()
        }
        XCTFail("\(element) is not on screen", file: file, line: line)
    }

    func menuItem(_ label: String) -> XCUIElement {
        let item = app.buttons[label].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), label)
        return item
    }

    func openDailyLog() {
        let journal = app.buttons["collection.Daily Log"]
        reveal(journal)
        journal.tap()
        XCTAssertTrue(app.buttons["note.\(page)"].waitForExistence(timeout: 5))
    }

    func openLisbon() {
        let lisbon = any("shared.collection.Lisbon")
        reveal(lisbon)
        lisbon.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
    }

    /// From a journal or Lisbon back to Home.
    func backToHome() {
        let home = app.buttons["Home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
    }

    /// The long-press menu's "Share to...", then a collection; Lisbon opens.
    func shareFromGrid(to collection: String) {
        app.buttons["note.\(page)"].press(forDuration: 1.2)
        menuItem("Share to...").tap()
        let row = any("shareTo.\(collection)")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 10), "the collection opens")
    }

    func copyCard() -> XCUIElement {
        let card = any("shared.page.\(page)")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        return card
    }

    func deleteFromGrid() {
        let cover = app.buttons["note.\(page)"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        cover.press(forDuration: 1.2)
        menuItem("Delete").tap()
    }

    /// From Home: Restore in the bin, then back to Home.
    func restoreFromBin() {
        let bin = app.buttons["home.trash"]
        reveal(bin)
        bin.tap()
        let restore = app.buttons["trash.restore.\(page)"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        backToHome()
    }

    func addTextBlock(_ text: String) {
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text)
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    func expectValue(_ element: XCUIElement, contains words: String, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) {
        let shows = NSPredicate(format: "value CONTAINS %@", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shows, object: element)],
                                        timeout: timeout), .completed,
                       "\(element.value ?? "") lacks \(words)", file: file, line: line)
    }

    func expectValue(_ element: XCUIElement, lacks words: String, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) {
        let gone = NSPredicate(format: "NOT (value CONTAINS %@)", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: gone, object: element)],
                                        timeout: timeout), .completed,
                       "\(element.value ?? "") still has \(words)", file: file, line: line)
    }

    func chooseForest() {
        app.buttons["home.settings"].tap()
        app.buttons["settings.appearance"].tap()
        app.buttons["appearance.forest"].tap()
        app.buttons["settings.back"].tap()
        app.buttons["settings.back"].tap()
    }

    func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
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
