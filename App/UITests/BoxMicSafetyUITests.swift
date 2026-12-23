import XCTest

/// The writing's two mics share one recorder (#291): the rules the
/// Dictation* tests check on the block's mic hold for the chat box's mic
/// too. Its words go into the box, as what to ask Mira.
final class BoxMicSafetyUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private var field: XCUIElement { app.descendants(matching: .any)["canvas.textEditor"] }
    private var ask: XCUIElement { app.descendants(matching: .any)["writing.ask"] }
    private var askValue: String { ask.value as? String ?? "" }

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

    private func waitFor(_ element: XCUIElement, _ comparison: String, _ value: String, timeout: TimeInterval) -> Bool {
        let match = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value \(comparison) %@", value), object: element
        )
        return XCTWaiter().wait(for: [match], timeout: timeout) == .completed
    }

    /// The app leaving ends the box's live take as if finished (#148): back
    /// in the app its words, timed from the home press, are in the box, and
    /// the block keeps its own.
    func testABoxTakeLiveWhenTheAppLeavesLandsInTheBox() {
        startWriting(["-TIME_TAKES"])
        app.startTake("style.mic")
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 4)
        app.activate()
        XCTAssertTrue(waitFor(ask, "MATCHES", #"Transcribed voice note \(mock\) \([1-3] s\)"#, timeout: 8),
                      "the take was dropped or stopped late: \(askValue)")
        XCTAssertEqual(field.value as? String, "Lunch", "the block keeps its words")
        XCTAssertTrue(app.buttons["keyboard.done"].exists, "still writing")
    }

    /// A call or Siri takes the audio while the box's take listens (#218):
    /// the take ends as if finished, its words land in the box, and the mic
    /// does not come back on.
    func testAnAudioInterruptionEndsABoxTake() {
        startWriting(["-AUDIO_INTERRUPT_AFTER", "1500"])
        app.startTake("style.mic")
        XCTAssertTrue(waitFor(ask, "==", "Transcribed voice note (mock)", timeout: 8),
                      "the take was not ended: \(askValue)")
        XCTAssertTrue(app.micAtRest("style.mic", timeout: 5), "the mic stayed on")
        XCTAssertEqual(field.value as? String, "Lunch", "the block keeps its words")
    }

    /// The transcriber unreachable (offline, or a 503): the caption over the
    /// rows says so under either mic, and nothing lands. VoiceOver hears it
    /// on the mic whose take it was, and only there (#292).
    func testAnUnreachableTranscriberSaysSoUnderEitherMic() {
        let hint = "Couldn't reach the transcriber -- try again?"
        for (mic, other) in [("style.mic", "block.mic"), ("block.mic", "style.mic")] {
            startWriting(["-FAIL_FIRST_TAKE"])
            app.take(mic)
            XCTAssertTrue(app.staticTexts[hint].waitForExistence(timeout: 8), "\(mic): the hint shows")
            XCTAssertEqual(app.buttons[mic].value as? String, hint, "\(mic): VoiceOver hears it on the mic")
            XCTAssertEqual(app.buttons[other].value as? String ?? "", "", "\(mic): not on the other mic")
            XCTAssertEqual(field.value as? String, "Lunch", "\(mic): nothing landed in the block")
            XCTAssertFalse(askValue.contains("Transcribed"), "\(mic): nothing landed in the box: \(askValue)")
        }
    }

    /// Takes of both mics, the box's slow to come back: each one's words
    /// land where its own mic puts them, never in the other's place: the
    /// box's come back after the block's take was let go of. Each take's
    /// words end with how long it recorded: the box's short, the block's
    /// long.
    func testEachMicsLateWordsLandInItsOwnPlace() {
        startWriting(["-TIME_TAKES", "-TRANSCRIBE_FIRST_DELAY", "12000"])
        app.take("style.mic", seconds: 0.5)
        app.take("block.mic", seconds: 6)
        let long = #"Lunch Transcribed voice note \(mock\) \(([6-9]|1[0-9]) s\)"#
        XCTAssertTrue(waitFor(field, "MATCHES", long, timeout: 15), "the block's take: \(field.value ?? "")")
        XCTAssertTrue(waitFor(ask, "MATCHES", #"Transcribed voice note \(mock\) \([0-3] s\)"#, timeout: 3),
                      "the box's take: \(askValue)")
    }

    /// Done with the block's take on its way and the box's listening: the
    /// box's take ends with nothing kept, the writing waits for the block's
    /// words only, and they land once.
    func testDoneWithBothMicsTakesOutKeepsOnlyTheBlocksWords() {
        startWriting(["-TRANSCRIBE_DELAY", "6000"])
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        app.startTake("style.mic")
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.buttons["keyboard.done"].exists, "Done waits for the block's words")
        XCTAssertTrue(app.buttons["keyboard.done"].waitForNonExistence(timeout: 10), "and ends once they land")
        let landed = app.staticTexts["Lunch Transcribed voice note (mock)"]
        XCTAssertTrue(landed.waitForExistence(timeout: 3), "the block's words landed, once")
        sleep(4)
        let probe = app.descendants(matching: .any).matching(identifier: "debug.state").firstMatch
        XCTAssertTrue(probe.label.contains("\"micLive\":0"), "a mic stayed on: \(probe.label)")
        XCTAssertTrue(landed.exists, "nothing of the box's take joined them")
    }

    /// Lets go of a block take and taps Done: the writing now waits for
    /// the block's words.
    private func pressDoneOnTheBlocksTake() {
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.buttons["keyboard.done"].exists, "Done waits for the block's words")
    }

    private func assertTheBoxMicIsHeld() {
        let mic = app.buttons["style.mic"]
        XCTAssertFalse(mic.isEnabled, "a take started now would be cleared, never sent")
        XCTAssertEqual(mic.value as? String, "Writing it down...", "VoiceOver hears why the mic waits")
        mic.tap()
        XCTAssertFalse(app.micListening("style.mic").waitForExistence(timeout: 1), "the held mic took a take")
    }

    /// #308: while Done waits for the block's words, the box's mic waits
    /// too: dimmed, not startable, and VoiceOver says why.
    func testDoneHoldsTheBoxMicUntilTheBlocksWordsLand() {
        startWriting(["-TRANSCRIBE_DELAY", "6000"])
        pressDoneOnTheBlocksTake()
        assertTheBoxMicIsHeld()
        XCTAssertTrue(app.buttons["keyboard.done"].waitForNonExistence(timeout: 10), "Done ends once they land")
        XCTAssertTrue(app.staticTexts["Lunch Transcribed voice note (mock)"].waitForExistence(timeout: 3))
    }

    /// Same, but the words do not come within Done's cap: the mic is held
    /// for the whole wait, and the writing ends without them.
    func testTheBoxMicStaysHeldUntilDonesWaitRunsOut() {
        startWriting(["-TRANSCRIBE_DELAY", "20000"])
        pressDoneOnTheBlocksTake()
        assertTheBoxMicIsHeld()
        Thread.sleep(forTimeInterval: 2)
        assertTheBoxMicIsHeld()
        XCTAssertTrue(app.buttons["keyboard.done"].waitForNonExistence(timeout: 10), "the wait ends at its cap")
        XCTAssertTrue(app.staticTexts["Couldn't catch those words."].exists)
        XCTAssertTrue(app.staticTexts["Lunch"].exists, "the block keeps its words")
    }

    /// Done while the box's take listens: the writing ends at once, the mic
    /// is let go of, and nothing of the take lands anywhere.
    func testDoneWhileTheBoxListensLeavesNoMicOn() {
        startWriting([])
        app.startTake("style.mic")
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 3), "Done does not wait for the box")
        sleep(3)
        let probe = app.descendants(matching: .any).matching(identifier: "debug.state").firstMatch
        XCTAssertTrue(probe.label.contains("\"micLive\":0"), "a mic stayed on: \(probe.label)")
        XCTAssertTrue(app.staticTexts["Lunch"].exists, "the block keeps its words")
        let spoken = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Transcribed")).firstMatch
        XCTAssertFalse(spoken.exists, "the box's take landed somewhere")
    }
}
