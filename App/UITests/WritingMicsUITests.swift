import XCTest

/// The writing's two mics as the writer meets them (#292): the block's mic
/// on the block's edge and the chat box's own.
final class WritingMicsUITests: TextToolUITestCase {
    private var field: XCUIElement { any("canvas.textEditor") }
    private var blockMic: XCUIElement { app.buttons["block.mic"] }
    private var boxMic: XCUIElement { app.buttons["style.mic"] }

    private func startWriting(_ words: String) {
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
    }

    /// The mock transcriber takes `milliseconds`: a take's words stay on
    /// their way.
    private func relaunch(transcribingFor milliseconds: Int) {
        app.terminate()
        app.launchArguments += ["-TRANSCRIBE_DELAY", "\(milliseconds)"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
    }

    private func waitForEnabled(_ element: XCUIElement) -> Bool {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        return XCTWaiter().wait(for: [enabled], timeout: 3) == .completed
    }

    // MARK: The other mic waits

    /// While one writing mic's take listens, the other mic waits --
    /// disabled and dimmed, so VoiceOver reads it as dimmed. Once the take
    /// is finished, its words on their way, the other mic is back.
    func testWhileOneMicListensTheOtherWaits() {
        relaunch(transcribingFor: 3000)
        startWriting("we walked")
        XCTAssertTrue(blockMic.waitForExistence(timeout: 5))
        XCTAssertTrue(blockMic.isEnabled, "the block's mic at rest")
        XCTAssertTrue(boxMic.isEnabled, "the box's mic at rest")

        app.startTake("block.mic")
        XCTAssertFalse(boxMic.isEnabled, "the box's mic waits while the block's take listens")
        app.finishTake("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        XCTAssertTrue(waitForEnabled(boxMic), "the box's mic is back once the block's take is finished")
        XCTAssertTrue(waitForField("==", "we walked Transcribed voice note (mock)", timeout: 8),
                      "the block's words land: \(fieldValue())")

        XCTAssertTrue(waitForEnabled(blockMic), "the block's mic at rest again")
        app.startTake("style.mic")
        XCTAssertFalse(blockMic.isEnabled, "the block's mic waits while the box's take listens")
        app.finishTake("style.mic")
        XCTAssertTrue(app.micWritingDown("style.mic").waitForExistence(timeout: 3))
        XCTAssertTrue(waitForEnabled(blockMic), "the block's mic is back once the box's take is finished")
    }

    // MARK: The block mic beside its block

    /// Drags `from` to `to`, both in window points, as a finger does.
    private func drag(from: CGPoint, to: CGPoint) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: from.x, dy: from.y))
            .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: to.x, dy: to.y)))
        Thread.sleep(forTimeInterval: 1)
    }

    /// The block written as `words`, written again from its menu, with its
    /// mic at rest.
    private func writeAgain(_ words: String) {
        app.letGoOfTheSelection()
        Thread.sleep(forTimeInterval: 1)
        editText(words)
        XCTAssertTrue(blockMic.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// A block moved to the screen's right edge leaves its mic no room
    /// there: the mic sits on the block's leading edge, halfway down,
    /// never over the block.
    func testTheBlockMicNeverSitsOverABlockAtTheRightEdge() {
        write("lake")
        let block = app.staticTexts["lake"]
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        let screen = app.windows.firstMatch.frame
        drag(from: CGPoint(x: block.frame.midX, y: block.frame.midY),
             to: CGPoint(x: screen.width * 0.78, y: screen.height * 0.3))
        writeAgain("lake")
        let words = field.frame, mic = blockMic.frame
        XCTAssertGreaterThan(words.maxX + 30, screen.maxX, "the block reaches the right edge: \(words)")
        XCTAssertFalse(mic.intersects(words), "the mic \(mic) is over the block \(words)")
        XCTAssertLessThan(mic.midX, words.minX, "on the block's leading edge: \(mic), \(words)")
        XCTAssertEqual(mic.midY, words.midY, accuracy: 12, "halfway down the block")
        XCTAssertTrue(screen.contains(mic), "on the screen: \(mic)")
    }

    /// A block as wide as the screen leaves its mic no room on either side:
    /// the mic sits just above the block's top trailing corner, never over
    /// the block.
    func testTheBlockMicNeverSitsOverABlockAsWideAsTheScreen() {
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("lake")
        // The words' area while written: the new block (206 of words
        // across, at the page's scale) less its 12 pt insets.
        let written = field.frame
        let scale = written.width / 206
        app.buttons["keyboard.done"].tap()
        let block = app.staticTexts["lake"]
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()
        Thread.sleep(forTimeInterval: 0.5)
        let screen = app.windows.firstMatch.frame
        // The bottom corner handles, 6 outside the block, go out to the
        // screen's sides.
        let reach = 18 * scale, bottom = block.frame.midY + written.height / 2 + reach
        drag(from: CGPoint(x: written.maxX + reach, y: bottom), to: CGPoint(x: screen.maxX - 2, y: bottom))
        drag(from: CGPoint(x: written.minX - reach, y: bottom), to: CGPoint(x: screen.minX + 2, y: bottom))
        writeAgain("lake")
        let words = field.frame, mic = blockMic.frame
        XCTAssertLessThan(words.minX, screen.minX + 30, "the block reaches the left edge: \(words)")
        XCTAssertGreaterThan(words.maxX + 30, screen.maxX, "and the right edge: \(words)")
        XCTAssertFalse(mic.intersects(words), "the mic \(mic) is over the block \(words)")
        XCTAssertLessThanOrEqual(mic.maxY, words.minY, "above the block: \(mic), \(words)")
        XCTAssertGreaterThan(mic.midX, words.midX, "toward its trailing corner")
        XCTAssertTrue(screen.contains(mic), "on the screen: \(mic)")
    }
}
