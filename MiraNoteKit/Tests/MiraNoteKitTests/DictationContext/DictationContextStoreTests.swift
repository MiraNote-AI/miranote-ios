import XCTest
@testable import MiraNoteKit

final class DictationContextStoreTests: XCTestCase {
    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func store(
        debounce: Duration = .milliseconds(1), directory: URL? = nil
    ) -> DictationContextStore {
        let directory = directory ?? tempDirectory()
        return DictationContextStore(
            lexiconStore: LexiconStore(file: directory.appendingPathComponent("lexicon.json")),
            correctionStore: CorrectionStore(file: directory.appendingPathComponent("corrections.json")),
            styleStore: DictationStyleStore(file: directory.appendingPathComponent("style.json")),
            debounce: debounce
        )
    }

    // "wo3 en2 he2 TJ chi1fan4" with a filler, and the same without it.
    private let raw = "\u{6211}\u{55EF}\u{548C} TJ \u{5403}\u{996D}"
    private let clean = "\u{6211}\u{548C} TJ \u{5403}\u{996D}"

    /// One dictation of `raw`/`clean` landing in a fresh block, then the
    /// session ending with the block reading `edit(shown)`.
    private func dictate(into store: DictationContextStore, edit: (String) -> String) async -> String {
        let shown = await store.chooseText(raw: raw, clean: clean)
        let blockID = UUID()
        await store.noteDictationBaseline(itemID: blockID, text: shown, words: shown)
        await store.captureCorrection(itemID: blockID, currentText: edit(shown))
        return shown
    }

    func testCleanTextIsShownByDefault() async {
        let shown = await store().chooseText(raw: raw, clean: clean)
        XCTAssertEqual(shown, clean)
    }

    func testReAddingFillersInThreeOfFiveDictationsSwitchesToRawAndPersists() async {
        let directory = tempDirectory()
        let store = store(directory: directory)
        let readd: (String) -> String = { [raw] _ in raw }
        _ = await dictate(into: store, edit: readd)
        _ = await dictate(into: store, edit: { $0 })
        _ = await dictate(into: store, edit: readd)
        let stillClean = await store.chooseText(raw: raw, clean: clean)
        XCTAssertEqual(stillClean, clean, "2 of 3 votes")
        _ = await dictate(into: store, edit: readd)
        let nowRaw = await store.chooseText(raw: raw, clean: clean)
        XCTAssertEqual(nowRaw, raw)
        let relaunched = await self.store(directory: directory).chooseText(raw: raw, clean: clean)
        XCTAssertEqual(relaunched, raw, "the preference survives a relaunch")
        let context = await store.currentContext()
        XCTAssertNil(context, "re-adding fillers is a style edit, never a learned correction")
    }

    func testIdenticalRawAndCleanCastNoVote() async {
        let store = store()
        for _ in 0..<5 {
            let shown = await store.chooseText(raw: "same", clean: "same")
            let blockID = UUID()
            await store.noteDictationBaseline(itemID: blockID, text: "same", words: shown)
            await store.captureCorrection(itemID: blockID, currentText: "same")
        }
        let shown = await store.chooseText(raw: raw, clean: clean)
        XCTAssertEqual(shown, clean)
    }

    func testCorrectionIsLearnedWhenCleanTextWasInserted() async {
        let store = store()
        _ = await dictate(into: store) { $0.replacingOccurrences(of: "TJ", with: "Trader Joe's") }
        let context = await store.currentContext()
        XCTAssertEqual(context?.corrections, [.init(from: "TJ", to: "Trader Joe's")])
        XCTAssertEqual(context?.hotwords.first, "Trader Joe's")
    }

    func testCorrectionPlusARestoredFillerLearnsOnlyTheCorrection() async {
        let store = store()
        _ = await dictate(into: store) { [raw] _ in raw.replacingOccurrences(of: "TJ", with: "Trader Joe's") }
        let context = await store.currentContext()
        XCTAssertEqual(context?.corrections, [.init(from: "TJ", to: "Trader Joe's")], "the filler stays out of it")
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
