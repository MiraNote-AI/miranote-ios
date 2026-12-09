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

    func testHotwordsAreDedupedCaseInsensitively() {
        let context = TranscriptionContext.build(
            lexicon: ["MiraNote", "miranote"],
            corrections: [CorrectionPair(from: "x", to: "MIRANOTE", lastUsed: now)]
        )
        XCTAssertEqual(context?.hotwords, ["MIRANOTE"], "the correction target wins the de-dup, being first")
    }

    func testHotwordsAreCappedAt200() {
        let lexicon = (0..<250).map { "term\($0)" }
        let context = TranscriptionContext.build(lexicon: lexicon, corrections: [])
        XCTAssertEqual(context?.hotwords.count, 200)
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
