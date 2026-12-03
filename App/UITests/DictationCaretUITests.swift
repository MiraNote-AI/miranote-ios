import XCTest

/// The writing box's dictation lands at the block's caret (team lead,
/// 2026-12-02), not after its last word: here the end of a word selected
/// with a double tap, as a person does.
final class DictationCaretUITests: TextSelectionAITestCase {
    func testTheWordsLandAtTheBlocksCaret() {
        writeBlock(lunch)
        select("Lunch", in: lunch)
        app.take("block.mic")
        let expected = "Lunch Transcribed voice note (mock) with Mei by the river. The ducks were loud."
        XCTAssertTrue(waitForField("==", expected, timeout: 6), "not at the caret: \(fieldValue())")
    }
}
