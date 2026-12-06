import XCTest
@testable import MiraNoteKit

final class RepeatLedgerTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_800_000_000)

    /// A ledger row exactly as the encoder wrote it before push modes existed.
    private let oldRow = """
    {"belongsTo":"2026-10-30","body":"Body","bucket":"scenery","groupKey":"g-A","identifier":"pt.A",\
    "isDebug":false,"notOpened":false,"photoIds":["LOCAL-1\\/L0\\/001","LOCAL-2\\/L0\\/001"],\
    "place":"Arboretum","pushId":"A","question":"What else?","questionType":"zoom",\
    "scheduledFor":"2027-01-15T08:00:00Z","score":{"a":0.6,"base":0.55,"bucket":"scenery","days":2,\
    "multiplier":1,"n":0.4,"p":0.2,"pushable":true,"r":1,"s":0.5,"total":0.55,"u":0}}
    """

    private func repeatEntry() -> LedgerEntry {
        var entry = PushLedgerTests.entry("R", at: at, debug: true)
        entry.mode = "repeat"
        entry.themeId = "0123456789abcdef-theme"
        entry.themeName = "Dinner at home"
        entry.roundUsages = [
            RoundUsage(promptTokens: 1000, completionTokens: 200, costCny: 0.01234, model: "qwen-vl"),
            RoundUsage(promptTokens: 500, completionTokens: 100, costCny: 0.00566, model: "qwen-vl")
        ]
        entry.roundTwoTries = ["too_few_photos"]
        return entry
    }

    func testOldLedgerWithoutModeDecodesAsLifeFragment() throws {
        let entry = try TriggerMemory.decoder.decode(LedgerEntry.self, from: Data(oldRow.utf8))
        XCTAssertEqual(entry.mode, "life_fragment")
        XCTAssertNil(entry.themeId)
        XCTAssertNil(entry.themeName)
        XCTAssertNil(entry.roundUsages)
        XCTAssertNil(entry.roundTwoTries)
        XCTAssertEqual(entry.pushId, "A")
        XCTAssertEqual(entry.photoIds.count, 2)
    }

    func testNewLifeFragmentRowDecodesAsLifeFragment() throws {
        let entry = PushLedgerTests.entry(at: at)
        XCTAssertEqual(entry.mode, "life_fragment")
        let back = try TriggerMemory.decoder.decode(LedgerEntry.self, from: TriggerMemory.encoder.encode(entry))
        XCTAssertEqual(back, entry)
    }

    func testRepeatDebugRowRoundTrips() throws {
        let entry = repeatEntry()
        let data = try TriggerMemory.encoder.encode(entry)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["mode"] as? String, "repeat")
        let back = try TriggerMemory.decoder.decode(LedgerEntry.self, from: data)
        XCTAssertEqual(back, entry)
        XCTAssertEqual(back.roundUsages?.count, 2)
        XCTAssertEqual(back.roundTwoTries, ["too_few_photos"])
    }

    /// Every stored property set away from its default (no nil, no false,
    /// no init value), so a field `init(from:)` forgets to decode fails it.
    private func everyFieldEntry() -> LedgerEntry {
        var entry = repeatEntry()
        entry.identifier = "pt.R-moved"
        entry.place = "Harbor"
        entry.deliveredAt = at.addingTimeInterval(60)
        entry.notDeliveredReason = "dropped"
        entry.openedAt = at.addingTimeInterval(120)
        entry.storyFinishedAt = at.addingTimeInterval(180)
        entry.madePageAt = at.addingTimeInterval(240)
        entry.madePageId = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")
        entry.menuAction = .notThisTheme
        entry.menuActionAt = at.addingTimeInterval(300)
        entry.removedReason = .menuTheme
        entry.removedAt = at.addingTimeInterval(360)
        entry.notOpened = true
        entry.themeScore = ThemeScore(days: 0.9, span: 0.8, recency: 0.7, user: 0.6, aesthetics: 0.5, total: 0.75,
                                      frozen: true)
        entry.roundTwoCalls = 2
        return entry
    }

    func testEveryLedgerFieldRoundTrips() throws {
        let entry = everyFieldEntry()
        for child in Mirror(reflecting: entry).children {
            let label = child.label ?? "?"
            let value = Mirror(reflecting: child.value)
            if value.displayStyle == .optional, value.children.isEmpty {
                XCTFail("\(label) is nil: set it so its decoding is tested")
            }
            if let flag = child.value as? Bool { XCTAssertTrue(flag, "\(label) is left at its default") }
        }
        let back = try TriggerMemory.decoder.decode(LedgerEntry.self, from: TriggerMemory.encoder.encode(entry))
        XCTAssertEqual(back, entry)
        let store = PushLedgerStore(file: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("ledger.json"))
        addTeardownBlock { try? store.clear() }
        try store.save([entry])
        XCTAssertEqual(store.load(), [entry], "the file store reads back every field")
    }

    func testPushRecordCarriesTheModeAndOldRecordsStillDecode() throws {
        let memory = TriggerMemoryTests.memory(ids: ["P1", "P2", "P3"], peak: "P1")
        let plain = PushRecord(pushId: "A", memory: memory, photoIds: ["P1": "L1"], createdAt: at, rank: 1,
                               score: 0.5, bucket: "b")
        let plainData = try TriggerMemory.encoder.encode(plain)
        let plainKeys = try XCTUnwrap(try JSONSerialization.jsonObject(with: plainData) as? [String: Any])
        XCTAssertNil(plainKeys["mode"])
        XCTAssertNil(try TriggerMemory.decoder.decode(PushRecord.self, from: plainData).mode)
        let usage = [RoundUsage(promptTokens: 1, completionTokens: 2, costCny: 0.5, model: "m")]
        let record = PushRecord(pushId: "R", memory: memory, photoIds: ["P1": "L1"],
                                createdAt: at, rank: 1, score: 0.5, bucket: "b", mode: "repeat",
                                themeId: "t1", themeName: "Name", roundUsages: usage, roundTwoTries: ["x"])
        let back = try TriggerMemory.decoder.decode(PushRecord.self, from: TriggerMemory.encoder.encode(record))
        XCTAssertEqual(back, record)
        XCTAssertEqual(back.mode, "repeat")
    }

    func testLedgerRowWithoutThemeScoreDecodes() throws {
        let entry = try TriggerMemory.decoder.decode(LedgerEntry.self, from: Data(oldRow.utf8))
        XCTAssertNil(entry.themeScore)
        XCTAssertNil(entry.roundTwoCalls)
    }

    func testLedgerRowWithThemeScoreRoundTrips() throws {
        var entry = repeatEntry()
        entry.themeScore = ThemeScore(days: 0.5, span: 0.4, recency: 0.3, user: 0.2, aesthetics: 0.1,
                                      total: 0.345, frozen: true)
        entry.roundTwoCalls = 2
        entry.removedReason = .menuTheme
        let back = try TriggerMemory.decoder.decode(LedgerEntry.self, from: TriggerMemory.encoder.encode(entry))
        XCTAssertEqual(back, entry)
        XCTAssertEqual(back.themeScore?.frozen, true)
        XCTAssertEqual(back.roundTwoCalls, 2)
        XCTAssertEqual(back.removedReason, .menuTheme)
    }

    /// A malformed or future-shaped score loses only the score, never the row.
    func testLedgerRowWithBadThemeScoreKeepsTheRow() throws {
        let bad = oldRow.dropLast() + #","themeScore":{"days":"x"},"roundTwoCalls":"two"}"#
        let entry = try TriggerMemory.decoder.decode(LedgerEntry.self, from: Data(bad.utf8))
        XCTAssertNil(entry.themeScore)
        XCTAssertNil(entry.roundTwoCalls)
        XCTAssertEqual(entry.pushId, "A")
        XCTAssertEqual(entry.photoIds.count, 2)
    }

    func testPushRecordWithBadThemeScoreKeepsTheRecord() throws {
        let memory = TriggerMemoryTests.memory(ids: ["P1", "P2", "P3"], peak: "P1")
        let score = ThemeScore(days: 1, span: 1, recency: 1, user: 1, aesthetics: 1, total: 1, frozen: false)
        let record = PushRecord(pushId: "R", memory: memory, photoIds: ["P1": "L1"], createdAt: at, rank: 1,
                                score: 0.5, bucket: "b", mode: "repeat", themeId: "t1", themeName: "Name",
                                themeScore: score)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: TriggerMemory.encoder.encode(record))
            as? [String: Any])
        json["themeScore"] = ["days": "x"]
        let data = try JSONSerialization.data(withJSONObject: json)
        let back = try TriggerMemory.decoder.decode(PushRecord.self, from: data)
        XCTAssertNil(back.themeScore)
        XCTAssertEqual(back.pushId, "R")
        XCTAssertEqual(back.themeId, "t1")
        XCTAssertEqual(back.memory, memory)
    }

    func testPushRecordThemeScoreRoundTrips() throws {
        let memory = TriggerMemoryTests.memory(ids: ["P1", "P2", "P3"], peak: "P1")
        let score = ThemeScore(days: 1, span: 1, recency: 1, user: 1, aesthetics: 1, total: 1, frozen: false)
        let record = PushRecord(pushId: "R", memory: memory, photoIds: ["P1": "L1"], createdAt: at, rank: 1,
                                score: 0.5, bucket: "b", mode: "repeat", themeScore: score)
        let back = try TriggerMemory.decoder.decode(PushRecord.self, from: TriggerMemory.encoder.encode(record))
        XCTAssertEqual(back, record)
    }

    func testCopiedLedgerHasThemeAndNoCoordinates() {
        let text = LedgerText.copy(entries: [repeatEntry(), PushLedgerTests.entry("B", at: at)], runs: [],
                                   counters: ScheduleCounters())
        XCTAssertTrue(text.contains("repeat | Dinner at home | 01234567"))
        XCTAssertFalse(text.contains("0123456789"))
        XCTAssertTrue(text.contains("cost 0.0180"))
        XCTAssertTrue(text.contains("tokens 1500/300"))
        XCTAssertTrue(text.contains("round 2 tries: too_few_photos"))
        XCTAssertFalse(text.contains("LOCAL-"))
        XCTAssertFalse(text.contains("g-R"))
        XCTAssertFalse(text.lowercased().contains("latitude"))
    }

    /// K3: the copied ledger JSON carries the repeat fields and no coordinates, image data or key.
    func testLedgerExportHasRepeatFieldsNoCoordinatesNoPhotosNoKey() throws {
        var entry = repeatEntry()
        entry.themeScore = ThemeScore(days: 1, span: 1, recency: 1, user: 1, aesthetics: 1, total: 1, frozen: false)
        entry.place = "Arboretum"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("ledger.json")
        let store = PushLedgerStore(file: file)
        try store.save([entry])
        let data = try store.exportJSON()
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let keys = Set(try XCTUnwrap(rows.first).keys)
        for key in ["themeId", "themeName", "themeScore", "roundUsages", "roundTwoTries"] {
            XCTAssertTrue(keys.contains(key), key)
        }
        XCTAssertTrue(keys.isDisjoint(with: ["lat", "lon", "latitude", "longitude", "location", "image", "imageData"]))
        // The usage counts are named "prompt_tokens" and "completion_tokens"; nothing else may say "token".
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
            .replacingOccurrences(of: "prompt_tokens", with: "")
            .replacingOccurrences(of: "completion_tokens", with: "")
        XCTAssertFalse(text.lowercased().contains("token"))
        XCTAssertNil(text.range(of: "sk-[A-Za-z0-9]", options: .regularExpression))
        XCTAssertFalse(text.contains("base64"))
        XCTAssertTrue(text.contains("Arboretum"), "the place goes out as its name")
        XCTAssertNil(text.range(of: #"-?\d{1,3}\.\d{3,}\s*,\s*-?\d{1,3}\.\d{3,}"#, options: .regularExpression),
                     "no number pair that looks like a coordinate")
        XCTAssertNil(text.range(of: #""(lat|lon|lng)""#, options: .regularExpression), "no lat/lon key")
    }
}
