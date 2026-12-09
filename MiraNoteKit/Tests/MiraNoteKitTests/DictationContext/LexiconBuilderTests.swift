import XCTest
@testable import MiraNoteKit

final class LexiconBuilderTests: XCTestCase {
    func testEnglishNamedEntitiesAreExtracted() {
        let terms = LexiconBuilder.extractTerms(from: "Barack Obama visited Paris last spring.")
        XCTAssertTrue(terms.contains("Barack Obama"), "got \(terms)")
        XCTAssertTrue(terms.contains("Paris"), "got \(terms)")
    }

    func testLatinPhraseInsideChineseTextJoinsIntoOnePhrase() {
        // "I today went to [Trader Joe's] bought things" -- the code-switch
        // phrase should land as one term, not two.
        let today = "\u{4ECA}\u{5929}", wentTo = "\u{53BB}\u{4E86}", bought = "\u{4E70}\u{4E86}\u{4E1C}\u{897F}"
        let text = "\u{6211}" + today + wentTo + " Trader Joe's " + bought
        let terms = LexiconBuilder.extractTerms(from: text)
        XCTAssertTrue(terms.contains("Trader Joe's"), "got \(terms)")
        XCTAssertFalse(terms.contains("Trader"), "should join, not split, the phrase")
    }

    func testSeparateLatinWordsNotAdjacentStayApart() {
        // A Chinese character splits "MiraNote" from "onboarding".
        let text = "MiraNote" + "\u{7684}" + "onboarding"
        let terms = LexiconBuilder.extractTerms(from: text)
        XCTAssertTrue(terms.contains("MiraNote"), "got \(terms)")
        XCTAssertTrue(terms.contains("onboarding"), "got \(terms)")
        XCTAssertFalse(terms.contains("MiraNote onboarding"))
    }

    /// A stopword inside an embedded Latin clause breaks the run, so "on
    /// the way to Trader Joe's" still yields "Trader Joe's" alone, not the
    /// whole clause.
    func testAStopwordInsideALatinClauseBreaksThePhrase() {
        let text = "\u{6211}" + " on the way to Trader Joe's " + "\u{4E86}"
        let terms = LexiconBuilder.extractTerms(from: text)
        XCTAssertTrue(terms.contains("Trader Joe's"), "got \(terms)")
        XCTAssertFalse(terms.contains { $0.lowercased().contains("way to") })
    }

    func testDuplicatesWithinOneTextAreDeduped() {
        let text = "\u{6211}\u{7528} MiraNote \u{548C} MIRANOTE \u{90FD}\u{5F88}\u{597D}"
        let terms = LexiconBuilder.extractTerms(from: text)
        XCTAssertEqual(terms.filter { $0.lowercased() == "miranote" }.count, 1)
    }

    func testEmptyTextYieldsNoTerms() {
        XCTAssertEqual(LexiconBuilder.extractTerms(from: ""), [])
    }
}
