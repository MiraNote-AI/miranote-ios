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

    /// Chinese and Japanese put no space between words: none goes in
    /// between their characters, at the end or mid-text. A Latin word
    /// beside them is still spaced.
    func testNoSpaceBetweenChineseCharacters() {
        // "jin tian tian qi" (today's weather) and "hen hao" (very good).
        let today = "\u{4ECA}\u{5929}", weather = "\u{5929}\u{6C14}", good = "\u{5F88}\u{597D}"
        XCTAssertEqual(DictatedWords.insert(good, into: today + weather, at: nil)?.text, today + weather + good)
        let landed = DictatedWords.insert(good, into: today + weather, at: 2)
        XCTAssertEqual(landed?.text, today + good + weather)
        XCTAssertEqual(landed?.caret, 4)
        // After the full stop, and before it.
        XCTAssertEqual(DictatedWords.insert(good, into: today + "\u{3002}", at: nil)?.text, today + "\u{3002}" + good)
        XCTAssertEqual(DictatedWords.insert(good, into: today + "\u{3002}", at: 2)?.text, today + good + "\u{3002}")
        // Japanese kana too ("kyou wa" + "desu").
        XCTAssertEqual(DictatedWords.insert("\u{3067}\u{3059}", into: "\u{4ECA}\u{65E5}\u{306F}", at: nil)?.text,
                       "\u{4ECA}\u{65E5}\u{306F}\u{3067}\u{3059}")
        XCTAssertEqual(DictatedWords.insert("OK", into: today, at: nil)?.text, today + " OK")
        XCTAssertEqual(DictatedWords.insert(good, into: "OK", at: nil)?.text, "OK " + good)
    }

    func testNoWordsChangeNothing() {
        XCTAssertNil(DictatedWords.insert("  \n", into: "keep me", at: 2))
    }
}
