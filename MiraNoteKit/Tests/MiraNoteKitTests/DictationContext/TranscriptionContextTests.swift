import XCTest
@testable import MiraNoteKit

final class TranscriptionContextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testEmptyInputBuildsNoContext() {
        XCTAssertNil(TranscriptionContext.build(lexicon: [], corrections: []))
    }

    func testCorrectionTargetsComeBeforeTheLexicon() {
        let context = TranscriptionContext.build(
            lexicon: ["MiraNote", "Paris"],
            corrections: [CorrectionPair(from: "TJ", to: "Trader Joe's", lastUsed: now)]
        )
        XCTAssertEqual(context?.hotwords, ["Trader Joe's", "MiraNote", "Paris"])
        XCTAssertEqual(context?.corrections, [.init(from: "TJ", to: "Trader Joe's")])
    }

    func testHotwordsAreDedupedExactlyKeepingCaseVariants() {
        let context = TranscriptionContext.build(
            lexicon: ["MiraNote", "miranote", "MiraNote"],
            corrections: [CorrectionPair(from: "x", to: "miranote", lastUsed: now)]
        )
        XCTAssertEqual(context?.hotwords, ["miranote", "MiraNote"], "the correction target leads; exact repeats go")
    }

    func testHotwordsAreCappedAt500KeepingTheRankingWithCorrectionTargetsFirst() {
        let lexicon = (0..<600).map { "term\($0)" }
        let corrections = [CorrectionPair(from: "TJ", to: "Trader Joe's", lastUsed: now)]
        let context = TranscriptionContext.build(lexicon: lexicon, corrections: corrections)
        XCTAssertEqual(context?.hotwords.count, 500)
        XCTAssertEqual(context?.hotwords.first, "Trader Joe's")
        XCTAssertEqual(context?.hotwords[1], "term0")
        XCTAssertEqual(context?.hotwords.last, "term498", "the lexicon's own order survives the cap")
    }

    func testLexiconStoreKeeps500Terms() {
        let terms = (0..<600).map { "term\($0)" }
        XCTAssertEqual(LexiconStore.merging(terms, into: [], at: now).count, 500)
    }

    func testHistoryKeepsTheLast300CharactersAndTravelsWithoutAnyLexicon() throws {
        let page = String(repeating: "a", count: 50) + String(repeating: "\u{6211}", count: 300)
        let context = try XCTUnwrap(TranscriptionContext.adding(history: page, to: nil))
        XCTAssertEqual(context.history, String(repeating: "\u{6211}", count: 300))
        XCTAssertEqual(context.hotwords, [])
        let value = try XCTUnwrap(context.multipartFieldValue())
        let decoded = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any]
        XCTAssertEqual(decoded?["history"] as? String, context.history)
    }

    func testBlankHistoryAddsNothing() {
        XCTAssertNil(TranscriptionContext.adding(history: "", to: nil))
        XCTAssertNil(TranscriptionContext.adding(history: nil, to: nil))
        let lexicon = TranscriptionContext(hotwords: ["MiraNote"], corrections: [])
        XCTAssertEqual(TranscriptionContext.adding(history: nil, to: lexicon), lexicon)
    }

    func testNoHistoryKeyWhenThereIsNone() throws {
        let value = try XCTUnwrap(TranscriptionContext(hotwords: ["MiraNote"], corrections: []).multipartFieldValue())
        XCTAssertFalse(value.contains("history"), "got \(value)")
    }

    func testFieldOver16KBDropsTheLeastImportantHotwordsFirst() throws {
        let hotwords = (0..<500).map { String(repeating: "\u{6211}", count: 12) + "\($0)" }
        let context = TranscriptionContext(hotwords: hotwords, corrections: [], history: "h")
        let value = try XCTUnwrap(context.multipartFieldValue())
        XCTAssertLessThanOrEqual(value.utf8.count, TranscriptionContext.maxFieldBytes)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any])
        let sent = try XCTUnwrap(decoded["hotwords"] as? [String])
        XCTAssertGreaterThan(sent.count, 300)
        XCTAssertEqual(sent, Array(hotwords.prefix(sent.count)), "only the tail is dropped")
        XCTAssertEqual(decoded["history"] as? String, "h")
    }

    /// Long correction pairs alone can pass 16 KB (100 pairs of 40 Chinese
    /// characters a side are about 26 KB): once no hotword is left, the
    /// oldest pairs (the tail) go too, so the field still fits.
    func testFieldOver16KBWithLongCorrectionsDropsTheOldestPairsOnceNoHotwordIsLeft() throws {
        let corrections = (0..<100).map {
            TranscriptionContext.CorrectionField(
                from: String(repeating: "\u{6211}", count: 38) + "\($0)",
                to: String(repeating: "\u{4F60}", count: 38) + "\($0)"
            )
        }
        let context = TranscriptionContext(hotwords: ["MiraNote"], corrections: corrections, history: "h")
        let value = try XCTUnwrap(context.multipartFieldValue())
        XCTAssertLessThanOrEqual(value.utf8.count, TranscriptionContext.maxFieldBytes)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any])
        let sent = try XCTUnwrap(decoded["corrections"] as? [[String: String]])
        XCTAssertGreaterThan(sent.count, 40)
        XCTAssertEqual(sent.map { $0["to"] }, corrections.prefix(sent.count).map(\.to), "only the tail is dropped")
        XCTAssertEqual(decoded["hotwords"] as? [String], [], "hotwords go first")
        XCTAssertEqual(decoded["history"] as? String, "h")
    }

    func testCorrectionsAreCappedAt100() {
        let corrections = (0..<150).map { CorrectionPair(from: "f\($0)", to: "t\($0)", lastUsed: now) }
        let context = TranscriptionContext.build(lexicon: [], corrections: corrections)
        XCTAssertEqual(context?.corrections.count, 100)
    }

    func testMultipartFieldValueIsCompactJSONMatchingTheServerShape() throws {
        let context = TranscriptionContext(
            hotwords: ["MiraNote"], corrections: [.init(from: "TJ", to: "Trader Joe's")]
        )
        let value = try XCTUnwrap(context.multipartFieldValue())
        let decoded = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any]
        XCTAssertEqual(decoded?["hotwords"] as? [String], ["MiraNote"])
        let corrections = decoded?["corrections"] as? [[String: String]]
        XCTAssertEqual(corrections, [["from": "TJ", "to": "Trader Joe's"]])
    }

    func testEmptyContextHasNoMultipartFieldValue() {
        XCTAssertNil(TranscriptionContext(hotwords: [], corrections: []).multipartFieldValue())
    }
}
