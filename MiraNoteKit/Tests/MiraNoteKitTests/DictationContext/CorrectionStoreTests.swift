import XCTest
@testable import MiraNoteKit

final class CorrectionStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("corrections.json")
    }

    // MARK: diff

    func testASingleWordReplacementIsKept() {
        let found = CorrectionStore.diff(baseline: "Lunch with TJ today", edited: "Lunch with Trader Joe's today")
        XCTAssertEqual(found?.from, "TJ")
        XCTAssertEqual(found?.to, "Trader Joe's")
    }

    func testAPureInsertionIsIgnored() {
        XCTAssertNil(CorrectionStore.diff(baseline: "Lunch today", edited: "Lunch with Sam today"))
    }

    func testAPureDeletionIsIgnored() {
        XCTAssertNil(CorrectionStore.diff(baseline: "Lunch with Sam today", edited: "Lunch today"))
    }

    func testIdenticalTextIsIgnored() {
        XCTAssertNil(CorrectionStore.diff(baseline: "same text", edited: "same text"))
    }

    func testAReplacementLongerThanAPhraseIsIgnored() {
        let longReplacement = String(repeating: "word ", count: 10).trimmingCharacters(in: .whitespaces)
        XCTAssertTrue(longReplacement.count > 40)
        let found = CorrectionStore.diff(baseline: "Notes: short", edited: "Notes: " + longReplacement)
        XCTAssertNil(found)
    }

    func testReplacementAtTheStartOrEndIsFound() {
        XCTAssertEqual(CorrectionStore.diff(baseline: "TJ today", edited: "Trader Joe's today")?.from, "TJ")
        XCTAssertEqual(CorrectionStore.diff(baseline: "today TJ", edited: "today Trader Joe's")?.to, "Trader Joe's")
    }

    /// Chinese has no spaces between words, so a misheard name surrounded
    /// by identical context must still be found whole, not split on a
    /// coincidentally shared leading character.
    func testAChineseNameReplacementWithNoSurroundingSpacesIsFound() {
        let prefix = "\u{6211}\u{4ECA}\u{5929}\u{89C1}\u{5230}", suffix = "\u{4E86}"
        let wrongName = "\u{5F20}\u{4F1F}", rightName = "\u{738B}\u{82B3}"
        let found = CorrectionStore.diff(baseline: prefix + wrongName + suffix, edited: prefix + rightName + suffix)
        XCTAssertEqual(found?.from, wrongName)
        XCTAssertEqual(found?.to, rightName)
    }

    // MARK: recording

    func testRecordingPrependsAndCapsAtCapacity() {
        var pairs: [CorrectionPair] = []
        for index in 0..<(CorrectionStore.capacity + 10) {
            pairs = CorrectionStore.recording(from: "f\(index)", to: "t\(index)", into: pairs, at: now)
        }
        XCTAssertEqual(pairs.count, CorrectionStore.capacity)
        XCTAssertEqual(pairs.first?.from, "f\(CorrectionStore.capacity + 9)", "most recent is first")
    }

    func testRecordingTheSamePairAgainMovesItToTheFrontInsteadOfDuplicating() {
        var pairs = CorrectionStore.recording(from: "TJ", to: "Trader Joe's", into: [], at: now)
        pairs = CorrectionStore.recording(from: "other", to: "thing", into: pairs, at: now)
        let later = now.addingTimeInterval(60)
        pairs = CorrectionStore.recording(from: "tj", to: "TRADER JOE'S", into: pairs, at: later)
        XCTAssertEqual(pairs.count, 2, "the TJ pair was matched case-insensitively, not duplicated")
        XCTAssertEqual(pairs.first?.from, "tj")
        XCTAssertEqual(pairs.first?.lastUsed, later)
    }

    // MARK: persistence

    func testSaveThenLoadRoundTrips() throws {
        let store = CorrectionStore(file: tempFile())
        let pairs = [CorrectionPair(from: "TJ", to: "Trader Joe's", lastUsed: now)]
        try store.save(pairs)
        XCTAssertEqual(store.load(), pairs)
    }

    func testLoadOfMissingFileIsEmpty() {
        XCTAssertEqual(CorrectionStore(file: tempFile()).load(), [])
    }
}
