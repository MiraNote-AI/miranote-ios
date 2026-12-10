import XCTest
@testable import MiraNoteKit

@MainActor
final class DictationHistoryTests: XCTestCase {
    private func editor(_ texts: [String]) -> (CanvasViewModel, [CanvasItem.ID]) {
        let items = texts.map { CanvasItem(content: .text(TextBlock(text: $0, pointSize: 15)), position: .zero) }
        return (CanvasViewModel(memory: Memory(items: items)), items.map(\.id))
    }

    func testEarlierBlocksThenTheBlockUpToTheCaret() {
        let (editor, ids) = editor(["Day one.", "Met TJ at noon", "Later block"])
        XCTAssertEqual(editor.dictationHistory(itemID: ids[1], caret: 6), "Day one.\nMet TJ")
        XCTAssertEqual(editor.dictationHistory(itemID: ids[1], caret: nil), "Day one.\nMet TJ at noon")
    }

    func testCaretIsAUTF16Offset() {
        // "wo3 \u{1F600} ni3": the emoji takes two UTF-16 units.
        let (editor, ids) = editor(["\u{6211}\u{1F600}\u{4F60}"])
        XCTAssertEqual(editor.dictationHistory(itemID: ids[0], caret: 3), "\u{6211}\u{1F600}")
    }

    func testKeepsTheLast300Characters() {
        let long = String(repeating: "a", count: 100) + String(repeating: "\u{6211}", count: 300)
        let (editor, ids) = editor([long])
        XCTAssertEqual(editor.dictationHistory(itemID: ids[0], caret: nil), String(repeating: "\u{6211}", count: 300))
    }

    func testNothingBeforeTheCaretIsNil() {
        let (editor, ids) = editor(["", "text"])
        XCTAssertNil(editor.dictationHistory(itemID: ids[1], caret: 0))
        XCTAssertNil(editor.dictationHistory(itemID: UUID(), caret: nil))
    }
}
