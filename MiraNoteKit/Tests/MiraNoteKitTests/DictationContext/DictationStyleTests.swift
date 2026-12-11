import XCTest
@testable import MiraNoteKit

final class DictationStyleTests: XCTestCase {
    // "wo3 en2 jin1tian1 qu4 le" (with a filler) and the same without it.
    private let raw = "\u{6211}\u{55EF}\u{4ECA}\u{5929}\u{53BB}\u{4E86}"
    private let clean = "\u{6211}\u{4ECA}\u{5929}\u{53BB}\u{4E86}"

    func testCleanIsTheDefaultAndRawWinsAtThreeOfTheLastFive() {
        var style = DictationStyle()
        XCTAssertEqual(style.choose(raw: raw, clean: clean), clean)
        style = style.recording(wantsRaw: true).recording(wantsRaw: false).recording(wantsRaw: true)
        XCTAssertFalse(style.prefersRaw, "2 of 3 is not yet 3")
        style = style.recording(wantsRaw: true)
        XCTAssertTrue(style.prefersRaw)
        XCTAssertEqual(style.choose(raw: raw, clean: clean), raw)
    }

    func testOldVotesFallOutOfTheWindowSoItFlipsBack() {
        var style = DictationStyle(votes: [true, true, true])
        XCTAssertTrue(style.prefersRaw)
        for _ in 0..<3 { style = style.recording(wantsRaw: false) }
        XCTAssertEqual(style.votes.count, 5)
        XCTAssertFalse(style.prefersRaw, "only 2 raw votes left in the last 5")
    }

    func testNoCleanTextMeansRaw() {
        XCTAssertEqual(DictationStyle(votes: [false]).choose(raw: raw, clean: nil), raw)
        XCTAssertEqual(DictationStyle().choose(raw: raw, clean: ""), raw)
    }

    func testReAddingAFillerToCleanTextVotesRawAndDiffsAgainstRaw() throws {
        let shown = DictatedTranscript(raw: raw, clean: clean, shown: clean)
        let baseline = "Notes: " + clean
        let review = try XCTUnwrap(
            DictationStyle.review(baseline: baseline, edited: "Notes: " + raw, transcript: shown)
        )
        XCTAssertTrue(review.wantsRaw)
        XCTAssertEqual(review.diffBase, "Notes: " + raw)
    }

    func testLeavingCleanTextAloneOrFixingAWordVotesClean() throws {
        let shown = DictatedTranscript(raw: raw, clean: clean, shown: clean)
        let untouched = try XCTUnwrap(DictationStyle.review(baseline: clean, edited: clean, transcript: shown))
        XCTAssertFalse(untouched.wantsRaw)
        let fixed = clean.replacingOccurrences(of: "\u{4ECA}\u{5929}", with: "\u{660E}\u{5929}")
        let review = try XCTUnwrap(DictationStyle.review(baseline: clean, edited: fixed, transcript: shown))
        XCTAssertFalse(review.wantsRaw)
        XCTAssertEqual(review.diffBase, clean)
    }

    func testDeletingAFillerFromRawTextVotesClean() throws {
        let shown = DictatedTranscript(raw: raw, clean: clean, shown: raw)
        let review = try XCTUnwrap(DictationStyle.review(baseline: raw, edited: clean, transcript: shown))
        XCTAssertFalse(review.wantsRaw)
        let untouched = try XCTUnwrap(DictationStyle.review(baseline: raw, edited: raw, transcript: shown))
        XCTAssertTrue(untouched.wantsRaw, "keeping the raw text as shown is a vote for it")
    }

    func testNoVoteWhenTheShownWordsAreGone() {
        let shown = DictatedTranscript(raw: raw, clean: clean, shown: clean)
        XCTAssertNil(DictationStyle.review(baseline: "something else", edited: "x", transcript: shown))
    }

    func testDistance() {
        XCTAssertEqual(DictationStyle.distance("kitten", "sitting"), 3)
        XCTAssertEqual(DictationStyle.distance("same", "same"), 0)
        XCTAssertEqual(DictationStyle.distance("", "abc"), 3)
    }

    func testStorePersistsAndSetsACorruptFileAside() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("style.json")
        let store = DictationStyleStore(file: file)
        XCTAssertEqual(store.load(), DictationStyle())
        try store.save(DictationStyle(votes: [true, false]))
        XCTAssertEqual(DictationStyleStore(file: file).load().votes, [true, false])
        try Data("nope".utf8).write(to: file)
        XCTAssertEqual(store.load(), DictationStyle())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
