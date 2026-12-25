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

    /// The mock transcriber takes `milliseconds` (8 s by default): a take's
    /// words stay on their way.
    private func relaunchWithASlowTranscriber(_ milliseconds: Int = 8000,
                                              delaying flag: String = "-TRANSCRIBE_DELAY") {
        app.terminate()
        app.launchArguments += [flag, "\(milliseconds)"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
    }

    private func waitForAsk(_ words: String, timeout: TimeInterval = 5) -> Bool {
        let reads = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", words), object: ask)
        return XCTWaiter().wait(for: [reads], timeout: timeout) == .completed
    }

    private func waitForEnabled(_ element: XCUIElement) -> Bool {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        return XCTWaiter().wait(for: [enabled], timeout: 3) == .completed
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

    /// #292: the box's words, landing, leave the caret with a writer who
    /// has gone back to the block since letting go of the take: the next
    /// key goes on in the block, and the words wait in the box.
    func testTheBoxsWordsLeaveTheCaretWithAWriterBackInTheBlock() {
        relaunchWithASlowTranscriber(6000)
        startWriting("we walked")
        ask.tap()
        app.take("style.mic")
        XCTAssertTrue(app.micWritingDown("style.mic").waitForExistence(timeout: 3))
        field.tap()
        XCTAssertTrue(waitForCaret(in: field), "the writer is back in the block")
        app.typeText(" x")
        XCTAssertTrue(app.micWritingDown("style.mic").exists, "typed while the box's words were on their way")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock)", timeout: 10), "into the box: \(askValue)")
        app.typeText("y")
        XCTAssertTrue(waitForField("==", "we walked xy"),
                      "the next key goes on in the block: block '\(fieldValue())', box '\(askValue)'")
        XCTAssertEqual(askValue, "Transcribed voice note (mock)", "the words wait in the box")
    }

    /// #292: a writer who did nothing since letting go of the box's take
    /// gets the caret in the box with its words, to edit them before Send.
    func testTheBoxsWordsTakeTheCaretWhenTheWriterStayedPut() {
        startWriting("we walked")
        ask.tap()
        app.take("style.mic")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock)"), "into the box: \(askValue)")
        XCTAssertTrue(waitForCaret(in: ask), "the caret is in the box with the words")
        app.typeText(" please")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock) please"), "the next key edits them: \(askValue)")
        XCTAssertEqual(fieldValue(), "we walked", "the block keeps its words")
    }

    /// The block's words land at a caret inside the block, and the caret
    /// moves just after them: the next key goes there, not to the block's
    /// end, where SwiftUI's own update of the field leaves it.
    func testTheBlocksWordsLeaveTheCaretJustAfterThemInsideTheBlock() {
        relaunchWithASlowTranscriber(1500)
        startWriting("we walked")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        app.take("block.mic")
        XCTAssertTrue(waitForField("==", "Transcribed voice note (mock) we walked"), "at the caret: \(fieldValue())")
        app.typeText("Z")
        XCTAssertTrue(waitForField("==", "Transcribed voice note (mock)Z we walked"), "after them: \(fieldValue())")
    }

    /// #307: the block's words landing move the block's caret, which is
    /// not the writer moving: the box's words, queued behind them, still
    /// take the caret.
    func testTheBoxsWordsTakeTheCaretPastTheBlocksWordsLanding() {
        relaunchWithASlowTranscriber(12000, delaying: "-TRANSCRIBE_FIRST_DELAY")
        startWriting("we walked")
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        app.take("style.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").exists, "both takes are on their way")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock)", timeout: 16), "into the box: \(askValue)")
        XCTAssertTrue(waitForCaret(in: ask), "the caret is in the box with the words")
        app.typeText(" please")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock) please"), "the next key edits them: \(askValue)")
        XCTAssertEqual(fieldValue(), "we walked Transcribed voice note (mock)", "the block has its own words")
    }

    /// The same when the block's take fails: nothing landed, and the
    /// writer still did not move.
    func testTheBoxsWordsTakeTheCaretPastABlockTakeThatFails() {
        app.launchArguments += ["-FAIL_FIRST_TAKE"]
        relaunchWithASlowTranscriber(12000, delaying: "-TRANSCRIBE_FIRST_DELAY")
        startWriting("we walked")
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        app.take("style.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").exists, "both takes are on their way")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock)", timeout: 16), "into the box: \(askValue)")
        XCTAssertTrue(waitForCaret(in: ask), "the caret is in the box with the words")
        app.typeText(" please")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock) please"), "the next key edits them: \(askValue)")
        XCTAssertEqual(fieldValue(), "we walked", "the failed take left the block alone")
    }

    /// The same, but the writer types on before the block's words land:
    /// the caret stays with the writer in the block.
    func testAWriterWhoTypedOnKeepsTheCaretPastTheBlocksWordsLanding() {
        relaunchWithASlowTranscriber(12000, delaying: "-TRANSCRIBE_FIRST_DELAY")
        startWriting("we walked")
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        app.take("style.mic")
        XCTAssertTrue(waitForCaret(in: field), "the writer is in the block")
        app.typeText(" x")
        XCTAssertTrue(app.micWritingDown("block.mic").exists, "typed before the block's words landed")
        XCTAssertTrue(waitForAsk("Transcribed voice note (mock)", timeout: 16), "into the box: \(askValue)")
        app.typeText("y")
        XCTAssertTrue(waitForField("==", "we walked x Transcribed voice note (mock)y"),
                      "the next key goes on in the block: block '\(fieldValue())', box '\(askValue)'")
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

    /// #283, the keyboard's Return in the box: it sends as Send does, so it
    /// waits for the block's take too, and once its words land Return
    /// rewrites the block with them.
    func testReturnWaitsForTheBlocksTakeStillBeingWrittenDown() {
        relaunchWithASlowTranscriber()
        startWriting("Lunch by the lake")
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        ask.tap()
        ask.typeText("make it warmer")
        // The key on its own, as a person presses it (`WritingAskReturn`).
        ask.typeText("\n")
        let spoken = "Lunch by the lake Transcribed voice note (mock)"
        XCTAssertTrue(waitForField("==", spoken, timeout: 12),
                      "Return rewrote the block before the spoken words landed: \(fieldValue())")
        XCTAssertEqual(askValue, "make it warmer", "the words wait in the box")
        XCTAssertFalse(app.buttons["style.ai.original"].exists, "no rewrite was asked for")
        ask.tap()
        ask.typeText("\n")
        XCTAssertTrue(waitForField("==", "(rewritten -- mock) \(spoken)"),
                      "Return rewrites the block with the spoken words: \(fieldValue())")
    }

    /// #283, the Polish row's chips: they rewrite the block itself, so they
    /// wait for the block's take as Send does. Once its words land they are
    /// the row's Original, and Expand expands the block with them.
    func testThePolishChipsWaitForATakeStillBeingWrittenDown() {
        relaunchWithASlowTranscriber()
        startWriting("we walked")
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        app.openTextRow("style.ai") // The row opens while the take is out.
        let expand = app.buttons["style.ai.expand"]
        XCTAssertFalse(expand.isEnabled, "Expand rewrites before the take's words land")
        XCTAssertFalse(app.buttons["style.ai.clean"].isEnabled, "Clean up waits too")
        XCTAssertFalse(app.buttons["style.ai.original"].isEnabled, "the whole row waits")
        expand.tap()
        let spoken = "we walked Transcribed voice note (mock)"
        XCTAssertTrue(waitForField("==", spoken, timeout: 12),
                      "Expand expanded the block before the take's words landed: \(fieldValue())")
        XCTAssertTrue(waitForEnabled(expand), "Expand is back once the words land")
        XCTAssertTrue(app.buttons["style.ai.original"].isSelected, "the block as it is now is the Original")
        expand.tap()
        XCTAssertTrue(waitForField("==", "\(spoken)\n\n(expanded draft -- mock)"),
                      "Expand expands the block with the take's words: \(fieldValue())")
        app.buttons["style.ai.original"].tap()
        XCTAssertTrue(waitForField("==", spoken), "the session's Original has the take's words: \(fieldValue())")
    }

    /// The box's own take holds the chips too, as it holds Send: the row
    /// waits while any take is out.
    func testTheBoxsTakeHoldsThePolishChipsToo() {
        relaunchWithASlowTranscriber()
        startWriting("we walked")
        app.openTextRow("style.ai")
        XCTAssertTrue(app.buttons["style.ai.expand"].isEnabled, "before the take")
        app.startTake("style.mic")
        XCTAssertFalse(app.buttons["style.ai.expand"].isEnabled, "while the box's take listens")
        app.finishTake("style.mic")
        XCTAssertTrue(app.micWritingDown("style.mic").waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["style.ai.expand"].isEnabled, "while the box's words are on their way")
    }

    /// The box's take, started while the block's is still being written
    /// down, never hides the block's: its mic still says "Writing it
    /// down...", and the chips still wait for its words.
    func testABoxTakeNeverHidesTheBlocksTakeStillBeingWrittenDown() {
        relaunchWithASlowTranscriber()
        startWriting("we walked")
        app.openTextRow("style.ai")
        app.take("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        app.startTake("style.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").exists, "the block's words are still on their way")
        XCTAssertFalse(app.buttons["style.ai.expand"].isEnabled, "Expand would rewrite the block without them")
        app.cancelTake("style.mic")
        XCTAssertTrue(waitForField("==", "we walked Transcribed voice note (mock)", timeout: 12),
                      "the block's words land: \(fieldValue())")
        XCTAssertTrue(waitForEnabled(app.buttons["style.ai.expand"]), "Expand is back once they land")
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
        let spoken = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Transcribed")).firstMatch
        XCTAssertFalse(spoken.exists, "the box's words landed nowhere")
    }
}
