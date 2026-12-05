import XCTest

/// A take's words on their way: the writing waits for them, the mic and
/// Send are held, and a take the system ends (the app leaving, a call)
/// still lands. The delay and transcript hooks are in
/// docs/testing/adversarial-harness.md.
final class DictationTakeOrderUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func startAMemory(_ arguments: [String]) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
    }

    private var field: XCUIElement { app.descendants(matching: .any)["canvas.textEditor"] }
    private var strip: XCUIElement { app.buttons["style.mic"] }

    /// A tap on the paper while a take's words are on their way waits for
    /// them: they land in the block, then the writing ends. Meanwhile the
    /// mic and Send are held (no second take, no rewrite without them).
    func testATapOnThePaperWaitsForTheWordsThenEndsTheWriting() {
        startAMemory(["-TRANSCRIBE_DELAY", "3000"])
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.take("style.mic")
        XCTAssertTrue(app.micWritingDown("style.mic").waitForExistence(timeout: 3))
        XCTAssertFalse(strip.isEnabled, "a second take while the words are on their way")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -1.5)).tap()
        XCTAssertTrue(app.buttons["keyboard.done"].exists, "the tap waits while the words are on their way")
        let landed = app.staticTexts["Lunch Transcribed voice note (mock)"]
        XCTAssertTrue(landed.waitForExistence(timeout: 10), "the words never landed")
        XCTAssertFalse(app.buttons["keyboard.done"].exists, "the tap ended the writing after them")
    }

    /// A live take when the app leaves the foreground ends as if finished:
    /// what it recorded lands in the block, and back in the app the block
    /// is still being written, keyboard up (#146).
    func testATakeLiveWhenTheAppLeavesLandsAndTheKeyboardComesBack() {
        startAMemory(["-TIME_TAKES"])
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.startTake("style.mic")
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 4)
        app.activate()
        // Seconds 1-3: the take ended at the home press, not on return
        // (that would be 5 s or more).
        let whole = #"Lunch Transcribed voice note \(mock\) \([1-3] s\)"#
        let typed = NSPredicate(format: "value MATCHES %@", whole)
        let inField = XCTNSPredicateExpectation(predicate: typed, object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [inField], timeout: 8), .completed,
                       "the take was dropped or stopped late: \(field.value ?? "")")
        XCTAssertTrue(app.buttons["keyboard.done"].exists, "the writing ended")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard did not come back")
        app.typeText("!")
        let more = NSPredicate(format: "value MATCHES %@", whole + "!")
        XCTAssertTrue(more.evaluate(with: field), "typing went elsewhere: \(field.value ?? "")")
    }

    /// A take whose request the trip away cut off (iOS suspends the app;
    /// here the first request fails) is sent again back in the app: its
    /// words land after the earlier text, no failure left on the strip.
    func testATakeCutOffByATripAwayIsSentAgainOnReturn() {
        startAMemory(["-FAIL_FIRST_TAKE"])
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.startTake("style.mic")
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 4)
        app.activate()
        let typed = NSPredicate(format: "value == %@", "Lunch Transcribed voice note (mock)")
        let inField = XCTNSPredicateExpectation(predicate: typed, object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [inField], timeout: 8), .completed,
                       "the take was lost: \(field.value ?? "")")
        XCTAssertFalse(app.staticTexts["Couldn't reach the transcriber -- try again?"].exists)
    }

    /// The Mira chat's take live when the app leaves ends as if finished,
    /// as the writing box's does (#150): back in the app its words are in
    /// the question, timed from the home press, not the return, and the
    /// question is still being written, keyboard up.
    func testAMiraTakeLiveWhenTheAppLeavesLandsAndTheKeyboardComesBack() {
        startAMemory(["-TIME_TAKES"])
        app.openMiraChat()
        app.startTake("mira.dictation")
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 4)
        app.activate()
        let whole = #"Transcribed voice note \(mock\) \([1-3] s\)"#
        let typed = NSPredicate(format: "value MATCHES %@", whole)
        let landed = XCTNSPredicateExpectation(predicate: typed, object: app.miraInput)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 8), .completed,
                       "the take was dropped or stopped late: \(app.miraInput.value ?? "")")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard did not come back")
        app.typeText("!")
        let more = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value MATCHES %@", whole + "!"),
                                             object: app.miraInput)
        XCTAssertEqual(XCTWaiter().wait(for: [more], timeout: 3), .completed,
                       "typing went elsewhere: \(app.miraInput.value ?? "")")
    }

    /// The Mira take's request cut off by the trip away (here the first
    /// request fails) is sent again back in the app: its words land, no
    /// failure left on the strip.
    func testAMiraTakeCutOffByATripAwayIsSentAgainOnReturn() {
        startAMemory(["-FAIL_FIRST_TAKE"])
        app.openMiraChat()
        app.startTake("mira.dictation")
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 4)
        app.activate()
        let typed = NSPredicate(format: "value == %@", "Transcribed voice note (mock)")
        let landed = XCTNSPredicateExpectation(predicate: typed, object: app.miraInput)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 8), .completed,
                       "the take was lost: \(app.miraInput.value ?? "")")
        let caption = app.staticTexts["mira.caption"]
        XCTAssertFalse(caption.exists && caption.label == "Couldn't reach the transcriber -- try again?")
    }

    // MARK: The system ends a live take (#218)

    private func waitFor(_ element: XCUIElement, value: String, timeout: TimeInterval) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter().wait(for: [match], timeout: timeout) == .completed
    }

    /// A call or Siri interrupts the audio while a take listens: the take
    /// ends as if finished, and the mic does not come back on.
    func testAnAudioInterruptionEndsATake() {
        startAMemory(["-AUDIO_INTERRUPT_AFTER", "1500"])
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.startTake("style.mic")
        XCTAssertTrue(waitFor(field, value: "Lunch Transcribed voice note (mock)", timeout: 8),
                      "the take was not ended: \(field.value ?? "")")
        XCTAssertTrue(app.micAtRest("style.mic", timeout: 5), "the mic stayed on")
    }

    /// The same in the Mira chat: the words land in the question.
    func testAnAudioInterruptionEndsAMiraTake() {
        startAMemory(["-AUDIO_INTERRUPT_AFTER", "1500"])
        app.openMiraChat()
        app.startTake("mira.dictation")
        XCTAssertTrue(waitFor(app.miraInput, value: "Transcribed voice note (mock)", timeout: 8),
                      "the take was dropped: \(app.miraInput.value ?? "")")
        XCTAssertTrue(app.micAtRest("mira.dictation", timeout: 5), "the mic stayed on")
    }

    /// x while the mic is still coming up (the first mic-permission alert):
    /// nothing was recorded, nothing lands, and no mic is left on.
    func testCancelWhileTheMicComesUpKeepsNothing() {
        startAMemory(["-MIC_START_DELAY", "1500"])
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.startTake("style.mic")
        app.cancelTake("style.mic")
        sleep(3)
        XCTAssertEqual(field.value as? String, "Lunch", "a take with nothing recorded landed")
        XCTAssertTrue(app.micAtRest("style.mic", timeout: 1), "the mic came on after all")
        let probe = app.descendants(matching: .any).matching(identifier: "debug.state").firstMatch
        XCTAssertTrue(probe.label.contains("\"micLive\":0"), "a mic stayed on: \(probe.label)")
    }
}
