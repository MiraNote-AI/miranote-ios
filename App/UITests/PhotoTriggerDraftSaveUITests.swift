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
