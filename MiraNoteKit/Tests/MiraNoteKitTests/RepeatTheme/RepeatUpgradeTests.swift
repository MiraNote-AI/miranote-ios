import XCTest
@testable import MiraNoteKit

/// Files the phase-1 build wrote (synthetic data, made with the phase-1
/// code at a97cdce) must load in the phase-2 build with nothing lost.
final class RepeatUpgradeTests: XCTestCase {
    private let folder = Fixtures.url("phase1")

    func testPhaseOneFilesLoadUnchanged() throws {
        let themes = ThemeLibrary(file: folder.appendingPathComponent("library.json")).load()
        XCTAssertEqual(themes.map(\.name), ["Dinner at home", "Soup nights"])
        XCTAssertEqual(themes[0].members.count, 3)
        XCTAssertEqual(themes[0].excluded, ["FAKE-9/L0/001"])

        let ledgerData = try Data(contentsOf: folder.appendingPathComponent("ledger.json"))
        let rows = try TriggerMemory.decoder.decode([Lenient<LedgerEntry>].self, from: ledgerData)
        let entries = PushLedgerStore(file: folder.appendingPathComponent("ledger.json")).load()
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(entries.count, 2)
        let repeatRow = try XCTUnwrap(entries.first { $0.mode == "repeat" })
        XCTAssertEqual(repeatRow.themeName, "Dinner at home")
        XCTAssertEqual(repeatRow.roundTwoTries, ["too_few_photos"])
        XCTAssertNil(repeatRow.themeScore)
        XCTAssertNil(repeatRow.roundTwoCalls)

        let records = PushRecordStore(directory: folder.appendingPathComponent("records")).all()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].mode, "repeat")
        XCTAssertNil(records[0].themeScore)

        for entry in entries {
            let back = try TriggerMemory.decoder.decode(LedgerEntry.self, from: TriggerMemory.encoder.encode(entry))
            XCTAssertEqual(back, entry)
        }
        for record in records {
            let back = try TriggerMemory.decoder.decode(PushRecord.self, from: TriggerMemory.encoder.encode(record))
            XCTAssertEqual(back, record)
        }
        let again = try JSONDecoder().decode([ThemeRow].self, from: JSONEncoder().encode(themes))
        XCTAssertEqual(again, themes)
    }
}
