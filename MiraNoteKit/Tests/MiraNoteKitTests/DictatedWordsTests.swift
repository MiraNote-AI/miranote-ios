import XCTest
@testable import MiraNoteKit

/// A dictation's words land at the caret, spaced from the words around
/// them, in every Mira composer.
final class DictatedWordsTests: XCTestCase {
    func testWordsFillAnEmptyField() {
        let landed = DictatedWords.insert("  a quiet morning ", into: "", at: nil)
        XCTAssertEqual(landed?.text, "a quiet morning")
        XCTAssertEqual(landed?.caret, 15)
    }

    func testWithNoCaretWordsGoAfterTheLastWord() {
        XCTAssertEqual(DictatedWords.insert("was slow", into: "Today", at: nil)?.text, "Today was slow")
        XCTAssertEqual(DictatedWords.insert("was slow", into: "Today ", at: nil)?.text, "Today was slow")
    }

    func testWordsLandAtTheCaretSpacedFromTheirNeighbours() {
        let landed = DictatedWords.insert("with Sam", into: "Lunch by the lake", at: 5)
        XCTAssertEqual(landed?.text, "Lunch with Sam by the lake")
        XCTAssertEqual(landed?.caret, 14)
    }

    func testAtTheStartTheWordsComeFirst() {
        XCTAssertEqual(DictatedWords.insert("Sunday:", into: "lunch", at: 0)?.text, "Sunday: lunch")
    }

    func testNoSpaceBeforePunctuation() {
        XCTAssertEqual(DictatedWords.insert("by the lake", into: "Lunch.", at: 5)?.text, "Lunch by the lake.")
    }

    func testACaretPastTheEndOrInsideAnEmojiIsSafe() {
        XCTAssertEqual(DictatedWords.insert("ok", into: "hi", at: 99)?.text, "hi ok")
        // The family emoji is 8 UTF-16 units; offset 3 is inside it.
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        XCTAssertEqual(DictatedWords.insert("ok", into: family, at: 3)?.text, family + " ok")
    }

    func testNoWordsChangeNothing() {
        XCTAssertNil(DictatedWords.insert("  \n", into: "keep me", at: 2))
    }
}
