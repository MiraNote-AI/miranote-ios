import XCTest

/// A page drafted from a push is kept only if touched or finished (A3).
extension PhotoTriggerUITests {
    /// Opens the newest push's story to its canvas draft.
    private func openDraft() {
        launch()
        pushAndWait()
        openLatestPush()
        skipToEnding(photos: 8).tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "the canvas opened")
    }

    private var ledgerText: String {
        app.descendants(matching: .any)["debug.triggerLedger"].firstMatch.label
    }

    private func waitForLedger(made: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let probe = app.descendants(matching: .any)["debug.triggerLedger"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 8), file: file, line: line)
        let predicate = NSPredicate(format: made ? "label CONTAINS ':made'" : "NOT (label CONTAINS ':made')")
        expectation(for: predicate, evaluatedWith: probe)
        waitForExpectations(timeout: 8)
    }

    /// The draft toast lives two seconds, and `waitForExistence` looks
    /// only once a second: two waits in a row after Home can miss it.
    /// This looks every tenth of a second.
    private func appears(_ element: XCUIElement, within timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    private func assertNoPageOnHome(file: StaticString = #filePath, line: UInt = #line) {
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 6), file: file, line: line)
        log.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.buttons["note.\(groupADate)"].exists, "no page was filed", file: file, line: line)
    }

    func testUntouchedPushDraftLeavesNoPage() {
        openDraft()
        app.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 6))
        waitForLedger(made: false)
        assertNoPageOnHome()
    }

    func testUntouchedPushDraftBackgroundedAndKilledLeavesNoPage() {
        openDraft()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.terminate()
        launch(keep: true)
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        waitForLedger(made: false)
        assertNoPageOnHome()
    }

    func testPushDraftDoneWithoutWritingIsFiled() {
        openDraft()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 6))
        waitForLedger(made: true)
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 4))
        log.tap()
        let cover = app.buttons["note.\(groupADate)"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertNotEqual(cover.value as? String, "Draft", "Save files a saved page")
    }

    /// QA 2026-12-01: a push already kept opens the page it made, not its
    /// story with Keep again, which made a second page.
    func testAKeptPushOpensThePageItMade() {
        openDraft()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 6))
        waitForLedger(made: true)
        openLatestPush()
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 10), "the page opens")
        XCTAssertFalse(photo(1, of: 8).exists, "not the story again")
        app.buttons["reading.back"].tap()
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 6))
        log.tap()
        let pages = app.buttons.matching(identifier: "note.\(groupADate)")
        XCTAssertTrue(pages.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(pages.count, 1, "one page for the push")
    }

    /// Its page deleted, a kept push plays its story again; kept again, it
    /// remembers the new page and opens that one next time, not the story
    /// with Keep again (a third page).
    func testAPushKeptAgainOpensItsNewPage() {
        openDraft()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 6))
        waitForLedger(made: true)
        let firstPage = ledgerText
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 6))
        log.tap()
        let page = app.buttons["note.\(groupADate)"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        page.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 5), "the page is in the bin")
        openLatestPush()
        skipToEnding(photos: 8).tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "kept again from its story")
        app.buttons["Save"].tap()
        // The new page reaches the ledger a moment after Save (the probe
        // shows its id); what the push then opens is the test.
        let probe = app.descendants(matching: .any)["debug.triggerLedger"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 8))
        let remembered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", firstPage),
                                                   object: probe)
        _ = XCTWaiter().wait(for: [remembered], timeout: 8)
        openLatestPush()
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 10), "the new page opens")
        XCTAssertFalse(photo(1, of: 8).exists, "not the story again")
        app.buttons["reading.back"].tap()
        XCTAssertTrue(log.waitForExistence(timeout: 6))
        log.tap()
        let pages = app.buttons.matching(identifier: "note.\(groupADate)")
        XCTAssertTrue(pages.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(pages.count, 1, "one page on the shelf for the push")
    }

    /// Its photos gone from the library (too few left for a story), a kept
    /// push still opens its page: the page holds copies of its own.
    func testAKeptPushOpensItsPageWithItsPhotosGone() {
        openDraft()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 6))
        waitForLedger(made: true)
        openLatestPush(["-TRIGGER-MISSING", "8"])
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 10), "the page opens")
    }

    /// R4: an edited draft is autosaved when the app leaves, so a kill
    /// in the background keeps it: back on Home after the relaunch, filed,
    /// and the ledger says a page was made.
    func testEditedPushDraftBackgroundedAndKilledIsFiled() {
        openDraft()
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("my own words")
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.staticTexts["my own words"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.terminate()
        launch(keep: true)
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8), "the page is on Home")
        waitForLedger(made: true)
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 4))
        log.tap()
        XCTAssertTrue(app.buttons["note.\(groupADate)"].waitForExistence(timeout: 5), "the page was filed")
    }

    /// #282: a draft the background autosave filed (the ledger says a page
    /// was made), emptied and left, leaves no page, and its photo copies
    /// go as an untouched draft's do. As after its page is deleted (#273),
    /// the push plays its story again, and Keep makes a new draft with
    /// copies of its own. Five photos missing: three on the draft, fewer
    /// to empty.
    func testAPushDraftEmptiedAfterTheBackgroundLeavesNoPage() {
        launch()
        pushAndWait()
        let files = imageFiles
        openLatestPush(["-TRIGGER-MISSING", "5"])
        skipToEnding(photos: 3).tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "the canvas opened")
        // A touch: no longer as it arrived, so the background pass files it.
        deleteOnCanvas(app.staticTexts[groupADate])
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        let photos = app.descendants(matching: .any).matching(identifier: "element.image")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 8), "back on the draft")
        for _ in 0..<3 { deleteOnCanvas(photos.firstMatch) }
        deleteOnCanvas(app.staticTexts["A quiet light on the table"])
        XCTAssertFalse(photos.firstMatch.exists)

        app.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 6))
        waitForLedger(made: true)
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 6))
        log.tap()
        let filed = NSPredicate(format: "identifier BEGINSWITH 'note.' AND identifier != 'note.add'")
        let covers = app.buttons.matching(filed)
        XCTAssertTrue(covers.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(covers.count, 2, "Daily Log keeps only its seeded pages")
        waitForImageFiles(files, "the draft's photo copies are gone")

        openLatestPush(["-TRIGGER-MISSING", "5"])
        skipToEnding(photos: 3).tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "kept again from its story")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 6))
        waitForImageFiles(files + 3, "the new page has copies of its own")
    }

    /// The image files the pages' store holds (`debug.imageFiles`), read
    /// on Home.
    private var imageFiles: Int {
        let probe = app.descendants(matching: .any)["debug.imageFiles"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 8))
        return Int(probe.label) ?? -1
    }

    private func waitForImageFiles(_ count: Int, _ message: String, file: StaticString = #filePath,
                                   line: UInt = #line) {
        let probe = app.descendants(matching: .any)["debug.imageFiles"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 8), file: file, line: line)
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "\(count)"),
                                                object: probe)
        XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: 5), .completed,
                       "\(message): \(probe.label) files, \(count) expected", file: file, line: line)
    }

    private func deleteOnCanvas(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), file: file, line: line)
        element.press(forDuration: 0.9)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), file: file, line: line)
        delete.tap()
    }

    /// Like any page changed and left with Home (#137): kept as a draft.
    func testEditedPushDraftIsFiledOnBack() {
        openDraft()
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("my own words")
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.staticTexts["my own words"].waitForExistence(timeout: 5))
        app.buttons["Home"].tap()
        let toast = app.descendants(matching: .any).matching(identifier: "draft.toast").firstMatch
        XCTAssertTrue(appears(toast, within: 6), "leaving says the page was kept as a draft")
        XCTAssertTrue(app.buttons["Start a memory"].exists)
        waitForLedger(made: true)
        let log = app.buttons["collection.Daily Log"]
        XCTAssertTrue(log.waitForExistence(timeout: 4))
        log.tap()
        let cover = app.buttons["note.\(groupADate)"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertEqual(cover.value as? String, "Draft")
    }
}
