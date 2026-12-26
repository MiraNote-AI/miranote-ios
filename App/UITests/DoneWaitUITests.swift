import XCTest

/// Done while a block take's words are on their way waits for them, at
/// most 10 s (`doneWaitCap`): what may not cut that wait short, and what a
/// take turned away during it leaves. The box's held mic is in
/// `BoxMicSafetyUITests`.
final class DoneWaitUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private var field: XCUIElement { app.descendants(matching: .any)["canvas.textEditor"] }
    private var done: XCUIElement { app.buttons["keyboard.done"] }
    private var landed: XCUIElement { app.staticTexts["Lunch Transcribed voice note (mock)"] }
    private var notCaught: XCUIElement { app.staticTexts["Couldn't catch those words."] }

    private let boxWordsGone = "What you said to Mira wasn't kept."

    private func caption(_ words: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// The last line announced to VoiceOver, from the app's state probe.
    private var announced: String {
        let probe = app.descendants(matching: .any).matching(identifier: "debug.state")
            .matching(NSPredicate(format: "label CONTAINS '\"scene\":\"canvas\"'")).firstMatch
        let state = try? JSONSerialization.jsonObject(with: Data(probe.label.utf8)) as? [String: Any]
        return state?["lastAnnouncement"] as? String ?? ""
    }

    /// A new block reading "Lunch", still being written.
    private func startWriting(_ arguments: [String]) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
    }

    // MARK: A box take Done drops (#377)

    /// The box's take, let go of first, is still being transcribed (15 s)
    /// when Done drops it: the block's words, back at once, land without it.
    func testADroppedBoxTakeNeverHoldsBackTheBlocksWords() {
        startWriting(["-TRANSCRIBE_FIRST_DELAY", "15000"])
        app.take("style.mic", seconds: 0.5)
        app.take("block.mic", seconds: 0.5)
        done.tap()
        XCTAssertTrue(landed.waitForExistence(timeout: 3), "the block's words waited for the dropped take")
        XCTAssertTrue(done.waitForNonExistence(timeout: 3), "the writing ends once they land")
        XCTAssertFalse(notCaught.exists)
    }

    /// The dropped take would be turned away with a 429 during the wait: no
    /// caption asks for a tap on the box's held mic, and the block's words
    /// land.
    func testADroppedBoxTakeSaysNothingWhenItIsTurnedAway() {
        startWriting(["-CAP_FIRST_TAKE", "-TRANSCRIBE_DELAY", "8000"])
        app.take("style.mic", seconds: 0.5)
        app.take("block.mic", seconds: 0.5)
        done.tap()
        XCTAssertTrue(done.exists, "Done waits for the block's words")
        let cap = caption("shared allowance")
        let deadline = Date().addingTimeInterval(12)
        while done.exists, Date() < deadline {
            XCTAssertFalse(cap.exists, "the dropped take's caption shows")
        }
        XCTAssertTrue(landed.waitForExistence(timeout: 3), "the block's words land")
    }

    // MARK: A take turned away during the wait (#378)

    /// The take Done waits for is turned away: the writing stays open with
    /// the reason, no paywall, and VoiceOver hears it. The mic's next tap
    /// sends the take again. A second Done then ends the writing.
    private func turnedAway(by answer: String = "-CAP_FIRST_TAKE", language: String? = nil, reason: String) {
        startWriting([answer, "-TRANSCRIBE_DELAY", "6000"]
            + (language.map { ["-AppleLanguages", "(\($0))"] } ?? []))
        app.take("block.mic", seconds: 0.5)
        done.tap()
        XCTAssertTrue(caption(reason).waitForExistence(timeout: 12), "the reason never showed")
        XCTAssertTrue(done.exists, "the writing ended")
        XCTAssertFalse(app.staticTexts["paywall.title"].waitForExistence(timeout: 2), "no paywall")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard went")
        XCTAssertEqual(announced, caption(reason).label, "VoiceOver hears the caption")
        sendAgain()
        XCTAssertTrue(done.exists, "the first Done is over: the resent take does not end the writing")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "a second Done ends the writing")
        XCTAssertTrue(landed.exists)
    }

    /// The mic's tap sends the kept take: its words land in the block.
    private func sendAgain() {
        app.buttons["block.mic"].tap()
        let sent = NSPredicate(format: "value == %@", "Lunch Transcribed voice note (mock)")
        let inField = XCTNSPredicateExpectation(predicate: sent, object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [inField], timeout: 14), .completed,
                       "the kept take was not sent again: \(field.value ?? "")")
    }

    func testATakeTurnedAwayDuringDoneKeepsTheWritingOpen() {
        turnedAway(reason: "shared allowance")
    }

    func testATakeTurnedAwayDuringDoneKeepsTheWritingOpenInSimplifiedChinese() {
        turnedAway(language: "zh-Hans", reason: "\u{5171}\u{4EAB}\u{989D}\u{5EA6}")
    }

    /// The same for a 503.
    func testATakeRefusedByABusyServerDuringDoneKeepsTheWritingOpen() {
        turnedAway(by: "-BUSY_FIRST_TAKE", reason: "The AI server could not do that right now.")
    }

    /// The 429 arrives while another element is being dragged, a drag that
    /// asked for the writing to end: the finger moving on does not end it,
    /// so the take and its caption are still there.
    func testATakeTurnedAwayDuringADragIsStillKept() {
        startWriting(["-CAP_FIRST_TAKE", "-TRANSCRIBE_DELAY", "3000"])
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Tea")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        // The upper block is the one written (a tap selects it, the next
        // opens it): the lower stays on screen on the smallest phone too.
        app.staticTexts["Lunch"].tap()
        app.staticTexts["Lunch"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.take("block.mic", seconds: 0.5)
        let other = app.staticTexts["Tea"]
        let before = other.frame
        let start = other.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        // About 6 s of dragging, the answer in the middle of it. Any slower
        // and the press opens the element's menu instead.
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 230, dy: 0)),
                    withVelocity: XCUIGestureVelocity(40), thenHoldForDuration: 0.1)
        XCTAssertTrue(caption("shared allowance").exists, "the drag took the kept take and its caption away")
        XCTAssertTrue(done.exists, "the writing ended")
        XCTAssertGreaterThan(other.frame.midX, before.midX + 150, "the drag did not move the element")
        sendAgain()
    }

    /// Done dropped the box's take, then the block's is turned away and the
    /// writing stays open: the caption says the box's words are gone too,
    /// in full at the largest text size (13 pt x 1.25, four lines).
    func testTheWritingKeptOpenSaysTheBoxsWordsAreGone() {
        startWriting(["-CAP_SECOND_TAKE", "-TRANSCRIBE_DELAY", "4000", "-TRANSCRIBE_FIRST_DELAY", "15000",
                      "-miranote.settings.textScale", "<real>1.25</real>"])
        app.take("style.mic", seconds: 0.5)
        app.take("block.mic", seconds: 0.5)
        done.tap()
        XCTAssertTrue(caption("shared allowance").waitForExistence(timeout: 10), "the reason never showed")
        XCTAssertTrue(done.exists, "the writing ended")
        let whole = " Tap the mic to send this recording again. \(boxWordsGone)"
        XCTAssertTrue(caption("shared allowance").label.hasSuffix(whole),
                      "not the whole caption: \(caption("shared allowance").label)")
        // The label holds the words a cut caption hides. One line short of
        // the five it may take, nothing is cut.
        let lines = caption("shared allowance").frame.height / (13 * 1.25)
        XCTAssertEqual(lines, 4, accuracy: 0.5, "the caption is cut, or takes all the lines it may")
        sendAgain()
    }

    /// The box's take was turned away before Done and kept: the block's,
    /// turned away during Done's wait, takes its place, so the caption says
    /// the box's words are gone.
    func testTheWritingKeptOpenSaysTheBoxsKeptTakeIsGone() {
        startWriting(["-CAP_FIRST_TAKE", "-CAP_SECOND_TAKE", "-TRANSCRIBE_DELAY", "4000"])
        app.take("style.mic", seconds: 0.5)
        app.buttons["block.mic"].tap()
        XCTAssertTrue(caption("shared allowance").waitForExistence(timeout: 10), "the box's take was not turned away")
        XCTAssertFalse(caption(boxWordsGone).exists, "the box's take is still kept")
        done.tap()
        XCTAssertTrue(caption(boxWordsGone).waitForExistence(timeout: 10),
                      "nothing says the box's words are gone: \(caption("shared allowance").label)")
        XCTAssertTrue(done.exists, "the writing ended")
        XCTAssertEqual(announced, caption(boxWordsGone).label, "VoiceOver hears the caption")
        sendAgain()
    }

    // MARK: A take that fails after the wait

    /// Done's wait ran out and ended the writing; the take fails later,
    /// while another block is being written: that writing says nothing.
    func testATakeFailingAfterTheWaitSaysNothingInTheNextWriting() {
        startWriting(["-FAIL_FIRST_TAKE", "-TRANSCRIBE_FIRST_DELAY", "18000"])
        app.take("block.mic", seconds: 0.5)
        let sent = Date()
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 14), "the wait ends at its cap")
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertLessThan(Date().timeIntervalSince(sent), 17, "the next writing opened after the take failed")
        let late = caption("Couldn't reach the transcriber")
        XCTAssertFalse(late.waitForExistence(timeout: 22 - Date().timeIntervalSince(sent)),
                       "the old take's caption shows in the next writing")
        XCTAssertTrue(done.exists, "still writing")
    }

    // MARK: A trip away during the wait (#379)

    /// Away for longer than the cap, the first request cut off: the take is
    /// sent again on return, its words land, then the writing ends.
    func testATripAwayDuringDoneNeverUsesUpTheWait() {
        startWriting(["-FAIL_FIRST_TAKE", "-TRANSCRIBE_DELAY", "6000"])
        app.take("block.mic", seconds: 0.5)
        done.tap()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 13)
        app.activate()
        XCTAssertTrue(landed.waitForExistence(timeout: 14), "the resent take's words were dropped")
        XCTAssertTrue(done.waitForNonExistence(timeout: 3), "the writing ends once they land")
        XCTAssertFalse(notCaught.exists)
    }
}
