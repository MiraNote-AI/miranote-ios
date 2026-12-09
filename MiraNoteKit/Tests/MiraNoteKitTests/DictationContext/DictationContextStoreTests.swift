import XCTest
@testable import MiraNoteKit

final class DictationContextStoreTests: XCTestCase {
    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func store(debounce: Duration = .milliseconds(1)) -> DictationContextStore {
        let directory = tempDirectory()
        return DictationContextStore(
            lexiconStore: LexiconStore(file: directory.appendingPathComponent("lexicon.json")),
            correctionStore: CorrectionStore(file: directory.appendingPathComponent("corrections.json")),
            debounce: debounce
        )
    }

    func testRebuildLexiconMergesExtractedTermsAndIsReadableAfterwards() async {
        let store = store()
        let text = "\u{6211}\u{5728} MiraNote \u{548C} Paris \u{73A9}"
        await store.rebuildLexicon(fromPageText: text).value
        let context = await store.currentContext()
        XCTAssertEqual(Set(context?.hotwords ?? []), ["MiraNote", "Paris"], "got \(context?.hotwords ?? [])")
    }

    func testRebuildLexiconDebouncesSoOnlyTheLastCallsWordsLand() async {
        let store = store(debounce: .milliseconds(200))
        _ = await store.rebuildLexicon(fromPageText: "\u{6211} first \u{7684}")
        await store.rebuildLexicon(fromPageText: "\u{6211} MiraNote \u{7684}").value
        let context = await store.currentContext()
        XCTAssertEqual(context?.hotwords, ["MiraNote"], "the first, cancelled call's words never landed")
    }

    func testDictationThenAnEditRecordsACorrectionAndFeedsTheLexicon() async {
        let store = store()
        let blockID = UUID()
        await store.noteDictationBaseline(itemID: blockID, text: "Lunch with TJ today")
        await store.captureCorrection(itemID: blockID, currentText: "Lunch with Trader Joe's today")
        let context = await store.currentContext()
        XCTAssertEqual(context?.corrections, [.init(from: "TJ", to: "Trader Joe's")])
        XCTAssertTrue(context?.hotwords.contains("Trader Joe's") ?? false, "got \(context?.hotwords ?? [])")
    }

    func testAnEditWithNoPrecedingDictationRecordsNoCorrection() async {
        let store = store()
        await store.captureCorrection(itemID: UUID(), currentText: "whatever the user typed")
        let context = await store.currentContext()
        XCTAssertNil(context)
    }

    func testTheBaselineIsConsumedOnce() async {
        let store = store()
        let blockID = UUID()
        await store.noteDictationBaseline(itemID: blockID, text: "Lunch with TJ today")
        await store.captureCorrection(itemID: blockID, currentText: "Lunch with Trader Joe's today")
        // A second, unrelated edit on the same block has nothing to diff
        // against -- the baseline was already consumed.
        await store.captureCorrection(itemID: blockID, currentText: "Lunch with Trader Joe's tonight")
        let context = await store.currentContext()
        XCTAssertEqual(context?.corrections.count, 1)
    }

    func testPersistsAcrossInstancesOfTheSameFiles() async {
        let directory = tempDirectory()
        let lexiconFile = directory.appendingPathComponent("lexicon.json")
        let correctionsFile = directory.appendingPathComponent("corrections.json")
        let first = DictationContextStore(
            lexiconStore: LexiconStore(file: lexiconFile), correctionStore: CorrectionStore(file: correctionsFile),
            debounce: .milliseconds(1)
        )
        await first.rebuildLexicon(fromPageText: "\u{6211} MiraNote \u{7684}").value

        let second = DictationContextStore(
            lexiconStore: LexiconStore(file: lexiconFile), correctionStore: CorrectionStore(file: correctionsFile)
        )
        let context = await second.currentContext()
        XCTAssertEqual(context?.hotwords, ["MiraNote"])
    }
}
