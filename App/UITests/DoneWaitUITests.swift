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

    private func caption(_ words: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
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
}
