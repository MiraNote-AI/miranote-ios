import XCTest

/// Dictation in the text accessory: split from CanvasEditorUITests for
/// size (the shared 250-line type cap).
final class DictationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITEST"]
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // Tap to dictate (Q1A, the mic on the block being written): the take
    // shows under the block; x keeps nothing.
    func testCancelKeepsNothing() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("held")

        app.startTake("block.mic")
        XCTAssertEqual(app.micListening("block.mic").label, "Listening, double-tap to finish")
        app.cancelTake("block.mic")
        XCTAssertTrue(app.micAtRest("block.mic", timeout: 3), "x ended the take")
        sleep(2)
        XCTAssertEqual(field.value as? String, "held", "nothing of the take landed")
    }

    // The check ends the take: "Writing it down..." under the block, then
    // the transcript lands at the block's caret -- here after the words already
    // there (deterministic mocks under -UITEST).
    func testDictationListensAndAppendsTranscript() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("note")

        XCTAssertEqual(app.buttons["block.mic"].label, "Dictate into page")
        app.take("block.mic")
        let appended = NSPredicate(format: "value == %@", "note Transcribed voice note (mock)")
        expectation(for: appended, evaluatedWith: field)
        waitForExpectations(timeout: 5)

        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(
            app.staticTexts["note Transcribed voice note (mock)"].waitForExistence(timeout: 5),
            "the transcript joined the words already in the block"
        )
    }
}
