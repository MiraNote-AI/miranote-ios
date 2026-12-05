import XCTest

/// Where a take's words go while writing (option B, 2026-12-02): the mic on
/// the block's edge writes into the page, at the block's caret; the chat
/// box's own mic fills the box, as what to ask Mira, never sent on its own.
final class BlockMicUITests: TextToolUITestCase {
    private var field: XCUIElement { any("canvas.textEditor") }
    private var ask: XCUIElement { app.descendants(matching: .any)["writing.ask"] }
    private var send: XCUIElement { app.buttons["writing.send"] }
    private var askValue: String { ask.value as? String ?? "" }

    private func startWriting(_ words: String) {
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
    }

    /// The mock transcriber takes 8 s: a take's words stay on their way.
    private func relaunchWithASlowTranscriber() {
        app.terminate()
        app.launchArguments += ["-TRANSCRIBE_DELAY", "8000"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
    }

    private func waitForAsk(_ words: String) -> Bool {
        let reads = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", words), object: ask)
        return XCTWaiter().wait(for: [reads], timeout: 5) == .completed
    }

    /// The mic sits on the block's trailing edge, halfway down, and its
    /// words land in the block; the box stays empty.
    func testTheBlockMicSitsOnTheBlockAndWritesIntoIt() {
        startWriting("we walked")
        let mic = app.buttons["block.mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        XCTAssertEqual(mic.label, "Dictate into page")
        let block = field.frame
        XCTAssertEqual(mic.frame.midY, block.midY, accuracy: 12, "halfway down the block")
        XCTAssertEqual(mic.frame.midX, block.maxX, accuracy: 24, "on its trailing edge")
        let writing = canvasState()["writing"] as? String ?? ""

        app.startTake("block.mic")
        XCTAssertGreaterThan(app.micListening("block.mic").frame.minY, block.maxY, "the take shows under the block")
        app.finishTake("block.mic")
        XCTAssertTrue(waitForField("==", "we walked Transcribed voice note (mock)"), "into the block: \(fieldValue())")
        XCTAssertFalse(askValue.contains("Transcribed"), "the box stays empty: \(askValue)")
        XCTAssertEqual(canvasState()["writing"] as? String, writing, "still writing the same block")
    }

    /// The box's mic: the words land in the box, the block keeps its words,
    /// nothing is sent; Send then rewrites the block as they ask.
    func testTheBoxMicFillsTheBoxAndKeepsTheWriting() {
        startWriting("we walked")
        let writing = canvasState()["writing"] as? String ?? ""
        XCTAssertEqual(app.buttons["style.mic"].label, "Dictate")
        ask.tap()
        app.startTake("style.mic")
        XCTAssertFalse(ask.value(forKey: "hasKeyboardFocus") as? Bool ?? false,
                       "the box, hidden under the take, gave up the keyboard")
        app.finishTake("style.mic")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock)"), "into the box: \(askValue)")
        XCTAssertEqual(fieldValue(), "we walked", "the block keeps its words")
        XCTAssertEqual(canvasState()["writing"] as? String, writing, "still writing the same block")
        sleep(1)
        XCTAssertEqual(fieldValue(), "we walked", "nothing was sent")

        send.tap()
        XCTAssertTrue(waitForField("==", "(rewritten -- mock) we walked"), "Send rewrites: \(fieldValue())")
    }

    /// #283: the block's take still being written down holds the box's
    /// Send (dimmed, and VoiceOver says why): a rewrite then would miss the
    /// spoken words, which would land on the rewritten block. Once they
    /// land, Send rewrites the block with them.
    func testSendWaitsForTheBlocksTakeStillBeingWrittenDown() {
        relaunchWithASlowTranscriber()
        startWriting("Lunch by the lake")
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        ask.tap()
        ask.typeText("make it warmer")
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        XCTAssertFalse(send.isEnabled, "Send would rewrite without the spoken words")
        XCTAssertEqual(send.value as? String, "Writing it down...", "VoiceOver hears why Send waits")
        send.tap()

        let spoken = "Lunch by the lake Transcribed voice note (mock)"
        XCTAssertTrue(waitForField("==", spoken, timeout: 12),
                      "the words land on the block as it was, not rewritten: \(fieldValue())")
        XCTAssertTrue(send.isEnabled, "Send is back once they land")
        send.tap()
        XCTAssertTrue(waitForField("==", "(rewritten -- mock) \(spoken)"),
                      "the rewrite has the spoken words: \(fieldValue())")
    }

    /// The Polish row waits for the block's take as Send does: Expand
    /// then would expand the block without the spoken words, which would
    /// land after the version.
    func testThePolishRowWaitsForTheBlocksTakeStillBeingWrittenDown() {
        relaunchWithASlowTranscriber()
        startWriting("Lunch by the lake")
        app.openTextRow("style.ai")
        let expand = app.buttons["style.ai.expand"]
        XCTAssertTrue(expand.isEnabled)
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        XCTAssertFalse(expand.isEnabled, "Expand would miss the spoken words")
        expand.tap()

        let spoken = "Lunch by the lake Transcribed voice note (mock)"
        XCTAssertTrue(waitForField("==", spoken, timeout: 12),
                      "the words land on the block as it was, not expanded: \(fieldValue())")
        XCTAssertTrue(expand.isEnabled, "the row is back once they land")
        expand.tap()
        XCTAssertTrue(waitForField("==", "\(spoken)\n\n(expanded draft -- mock)"),
                      "the version has the spoken words: \(fieldValue())")
    }

    /// Done while the box's take is written down: the writing ends at once
    /// -- Done waits for the block's words only -- and the box's words,
    /// which have nowhere to go, are dropped quietly.
    func testDoneDuringTheBoxTakeEndsTheWritingAndDropsIt() {
        relaunchWithASlowTranscriber()
        startWriting("we walked")
        ask.tap()
        app.take("style.mic")
        XCTAssertTrue(app.micWritingDown("style.mic").waitForExistence(timeout: 3))
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 3), "Done does not wait for the box's words")
        XCTAssertFalse(app.staticTexts["Couldn't catch those words."].exists, "no words of the page were lost")
        sleep(9)
        XCTAssertTrue(app.staticTexts["we walked"].exists, "the block keeps its words")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Transcribed")).firstMatch.exists,
                       "the box's words landed nowhere")
    }
}
