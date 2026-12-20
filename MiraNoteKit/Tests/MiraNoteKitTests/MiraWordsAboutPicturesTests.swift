import XCTest
@testable import MiraNoteKit

/// Asks for words about a picture must never restyle the picture. Since
/// ios #166 they go to Mira (a canvas turn, where she writes the words with
/// add_text) rather than the local caption path.
@MainActor
final class MiraWordsAboutPicturesTests: XCTestCase {
    private func editorWithPhoto() -> CanvasViewModel {
        let editor = CanvasViewModel(memory: Memory())
        _ = editor.addImages(
            [ImageRef(displayName: "sunset", fileName: "p.png")],
            around: CGPoint(x: 150, y: 100))
        return editor
    }

    private func assertWordsGoToMira(_ ask: String, line: UInt = #line) {
        let intent = MiraIntent.classify(ask, editor: editorWithPhoto())
        guard case .canvasTurn = intent else {
            return XCTFail("expected a canvas turn (words, not a restyle), got \(intent)", line: line)
        }
    }

    func testMengsExactPhraseIsWordsNotARestyle() {
        // Device repro 2026-07-11: this restyled the photo.
        assertWordsGoToMira("Add a text to describe the picture")
    }

    func testDescribeThePhotoIsWords() {
        assertWordsGoToMira("describe the photo")
    }

    func testChineseDescribeIsWords() {
        // "miaoshu yixia zhaopian" -- describe the photo.
        assertWordsGoToMira("\u{63CF}\u{8FF0}\u{4E00}\u{4E0B}\u{7167}\u{7247}")
    }

    func testAddAFewWordsAboutThePhotoIsWords() {
        // Review catch: same bug class, different phrasing -- the guard
        // list and the caption list must be ONE list.
        assertWordsGoToMira("add a few words about the photo")
    }

    func testChineseAddWordsToThePhotoIsWords() {
        // "gei zhaopian jia yi duan wenzi" -- add a passage to the photo.
        assertWordsGoToMira("\u{7ED9}\u{7167}\u{7247}\u{52A0}\u{4E00}\u{6BB5}\u{6587}\u{5B57}")
    }

    func testFreeEditStillWorksWithoutWordCues() {
        let editor = editorWithPhoto()
        let intent = MiraIntent.classify("make the photo feel like autumn", editor: editor)
        guard case .editPhoto = intent else {
            return XCTFail("expected editPhoto, got \(intent)")
        }
    }

    func testZeroPhotoFilterAskGetsTheHonestQuestion() {
        let editor = CanvasViewModel(memory: Memory())
        let intent = MiraIntent.classify("make the photo black and white", editor: editor)
        guard case .clarifyPhoto(let question) = intent else {
            return XCTFail("expected clarifyPhoto, got \(intent)")
        }
        XCTAssertTrue(question.contains("No photo"), "zero photos must not say 'more than one'")
    }
}
