import MiraNoteKit
import UIKit
import XCTest
@testable import MiraNote

/// #238: the words selected in the block when the caret moves to the chat
/// box. The block's field keeps its selection there but draws none, so the
/// box's Go and its caption work from what the field had when it ended
/// editing; the field taking the caret back lets it go. Driven with a
/// plain text view named as the block's field is.
@MainActor
final class WritingSelectionSnapshotTests: XCTestCase {
    private let walk = "we walked until the lights came on"

    private func field(_ text: String, selected: NSRange, identifier: String = "canvas.textEditor") -> UITextView {
        let view = UITextView()
        view.text = text
        view.accessibilityIdentifier = identifier
        view.selectedRange = selected
        return view
    }

    func testTheSelectionTakenWhenTheBlockEndsEditingIsUsed() {
        var snapshot = WritingSelectionSnapshot()
        snapshot.fieldEnded(field(walk, selected: NSRange(location: 20, length: 6)))
        XCTAssertEqual(snapshot.range, NSRange(location: 20, length: 6))

        let selection = WordSelection(snapshot.range, in: walk)
        XCTAssertEqual(selection.scope?.selected, "lights", "Go and the caption act on these words")
        let around = TextSurroundings(before: "we walked until the ", after: " came on")
        XCTAssertEqual(selection.scope?.surroundings, around)
    }

    func testItIsClearedWhenTheBlockTakesTheCaretBack() {
        var snapshot = WritingSelectionSnapshot()
        let block = field(walk, selected: NSRange(location: 20, length: 6))
        snapshot.fieldEnded(block)
        block.selectedRange = NSRange(location: 3, length: 0)
        snapshot.fieldBegan(block)
        XCTAssertNil(snapshot.range)
        XCTAssertEqual(WordSelection(snapshot.range, in: walk), .caret, "Go acts on the whole block")
    }

    func testACaretInTheBlockKeepsNothing() {
        var snapshot = WritingSelectionSnapshot()
        snapshot.fieldEnded(field(walk, selected: NSRange(location: 20, length: 6)))
        snapshot.fieldEnded(field(walk, selected: NSRange(location: 34, length: 0)))
        XCTAssertNil(snapshot.range)
    }

    func testOnlyTheBlocksFieldCounts() {
        var snapshot = WritingSelectionSnapshot()
        snapshot.fieldEnded(field(walk, selected: NSRange(location: 20, length: 6)))
        let box = field("make it warmer", selected: NSRange(location: 0, length: 4), identifier: "writing.ask")
        snapshot.fieldEnded(box)
        snapshot.fieldBegan(box)
        XCTAssertEqual(snapshot.range, NSRange(location: 20, length: 6), "the chat box's own field is not the block")
        snapshot.fieldEnded(nil)
        XCTAssertEqual(snapshot.range, NSRange(location: 20, length: 6))
        snapshot.clear()
        XCTAssertNil(snapshot.range, "typing or dictation lets it go")
    }

    // MARK: What is selected

    func testWhatIsSelected() {
        XCTAssertEqual(WordSelection(nil, in: walk), .caret)
        XCTAssertEqual(WordSelection(NSRange(location: 19, length: 1), in: walk), .caret, "a space")
        XCTAssertEqual(WordSelection(NSRange(location: 20, length: 6), in: walk, composing: true), .caret)
        XCTAssertEqual(WordSelection(NSRange(location: 0, length: 34), in: walk), .wholeBlock)
        XCTAssertEqual(WordSelection(NSRange(location: 21, length: 2), in: walk).scope?.selected, "lights")
    }

    // MARK: The caption

    func testTheCaptionWordsAreOneLineCutInTheMiddle() {
        XCTAssertEqual(CanvasScene.captionWords("lights"), "lights")
        XCTAssertEqual(CanvasScene.captionWords("came on\nand the street"), "came on and the street")
        let long = "we walked until the lights came on and the street went quiet"
        let cut = CanvasScene.captionWords(long)
        XCTAssertEqual(cut.count, 30)
        XCTAssertEqual(cut, "we walked unti\u{2026}reet went quiet")
    }

    // MARK: Today's Expand with words selected

    func testTheAdditionOfTodaysExpandIsWhatFollowsTheBlock() {
        let expanded = walk + "\n\n(expanded draft -- mock)"
        let added = CanvasScene.addition(to: walk, in: expanded)
        XCTAssertEqual((expanded as NSString).substring(with: added), "(expanded draft -- mock)")
        let joined = "Took the kids to the beach this afternoon and played until sunset."
        let carried = CanvasScene.addition(to: "Took the kids to the beach this afternoon and", in: joined)
        XCTAssertEqual((joined as NSString).substring(with: carried), "played until sunset.")
    }

    // MARK: The words each version selects

    func testEachVersionSelectsItsWords() throws {
        let item = CanvasItem(content: .text(TextBlock(text: walk)), position: .zero,
                              size: CGSize(width: 230, height: 60))
        let scope = try XCTUnwrap(TextSelectionScope(block: walk, selection: NSRange(location: 20, length: 6)))
        var state = RewriteState(session: TextRewriteSession(original: walk), original: item, scope: scope)
        XCTAssertEqual(state.shownWords, NSRange(location: 20, length: 6), "Original: the words as selected")
        XCTAssertFalse(state.showsAVersion)

        let (cleaned, words) = scope.splice("(cleaned -- mock) lights")
        state.newWords[.clean] = words
        _ = state.session.select(.clean)
        _ = state.session.resolve(.clean, of: walk, with: cleaned)
        XCTAssertEqual(state.shownWords, NSRange(location: 20, length: 24))
        XCTAssertTrue(state.showsAVersion)

        state.endScope()
        XCTAssertNil(state.shownWords, "the whole block selects nothing, as before")
    }
}
