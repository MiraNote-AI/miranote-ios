import XCTest
@testable import MiraNoteKit

final class ThemeCooldownTests: XCTestCase {
    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()
    private let slot = Date(timeIntervalSince1970: 20_000 * 86_400 + 20 * 3_600)
    private var records: [String: ThemePhoto] = [:]

    override func setUp() {
        super.setUp()
        records = [:]
    }

    private func date(daysAgo: Int) -> Date { slot.addingTimeInterval(-Double(daysAgo) * 86_400) }

    /// A theme whose members were taken `days` days before the slot, one per day.
    private func row(_ id: String, parent: String? = nil, days: [Int] = Array(1...6)) -> ThemeRow {
        let members = days.map { "\(id)-p\($0)" }
        for (member, day) in zip(members, days) {
            records[member] = ThemePhoto(id: member, takenAt: date(daysAgo: day), location: nil, labels: [],
                                         aesthetics: nil, faces: 0, isTheme: true, print: Data(), printRevision: 1)
        }
        return ThemeRow(id: id, kind: parent == nil ? .big : .small, parentId: parent, name: "n", noun: "x",
                        samePart: "y", split: nil, status: .active, center: nil, rule: nil, members: members,
                        lastAskedCount: 0, flagged: false, followRatio: nil, where: nil)
    }

    private func push(_ theme: String, daysAgo: Int, id: String? = nil) -> LedgerEntry {
        var entry = PushLedgerTests.entry(id ?? "\(theme)-\(daysAgo)", at: date(daysAgo: daysAgo))
        entry.mode = "repeat"
        entry.themeId = theme
        return entry
    }

    private func blocked(_ rows: [ThemeRow], _ ledger: [LedgerEntry], tries: [String: Date] = [:],
                         tuning: RepeatTuning = .standard) -> [String: String] {
        ThemeCooldown.blocked(rows: rows, ledger: ledger, records: records, tries: tries, tuning: tuning,
                              at: slot, calendar: calendar)
    }

    func testCooldownGrowsWithPushesInAYear() {
        let theme = row("T")
        for (count, wait) in [(1, 60), (2, 80), (3, 100), (4, 120), (5, 140)] {
            // The older pushes sit 200+ days back; the last one is `wait` or `wait - 1` days back.
            let older = (1..<count).map { push("T", daysAgo: 200 + $0 * 10) }
            let shy = blocked([theme], older + [push("T", daysAgo: wait - 1)])
            XCTAssertEqual(shy["T"], "cooldown: 1 days left", "push \(count)")
            XCTAssertNil(blocked([theme], older + [push("T", daysAgo: wait)])["T"], "push \(count)")
        }
    }

    func testPushOverAYearOldNoLongerCounts() {
        let theme = row("T")
        let ledger = [push("T", daysAgo: 400), push("T", daysAgo: 60)]
        XCTAssertNil(blocked([theme], ledger)["T"])
        XCTAssertNotNil(blocked([theme], [push("T", daysAgo: 400), push("T", daysAgo: 59)])["T"])
    }

    func testCooldownNeedsFiveNewDays() {
        let four = row("T", days: [1, 2, 3, 4])
        XCTAssertEqual(blocked([four], [push("T", daysAgo: 60)])["T"], "needs 5 new days (4)")
        // Photos taken before the last push do not count.
        let old = row("U", days: [1, 2, 3, 4, 70, 80])
        XCTAssertEqual(blocked([old], [push("U", daysAgo: 60)])["U"], "needs 5 new days (4)")
        let five = row("V", days: [1, 2, 3, 4, 5, 5])
        XCTAssertNil(blocked([five], [push("V", daysAgo: 60)])["V"])
    }

    func testSiblingThirtyDaysBothDirections() {
        let rows = [row("P"), row("A", parent: "P"), row("B", parent: "P"), row("X")]
        for sign in [1, -1] {
            let other = [push("A", daysAgo: 29 * sign)]
            XCTAssertEqual(blocked(rows, other)["B"], "sibling A: 30-day gap", "sign \(sign)")
            XCTAssertNil(blocked(rows, [push("A", daysAgo: 30 * sign)])["B"], "sign \(sign)")
            // Parent and child count; a different family does not.
            XCTAssertNotNil(blocked(rows, other)["P"])
            XCTAssertNotNil(blocked(rows, [push("P", daysAgo: 29 * sign)])["A"])
            XCTAssertNil(blocked(rows, other)["X"])
        }
    }

    func testTakenBackPushDoesNotCount() {
        let rows = [row("P"), row("A", parent: "P"), row("B", parent: "P")]
        var removed = push("A", daysAgo: 10, id: "r")
        removed.removedAt = date(daysAgo: 9)
        removed.removedReason = .missing
        var dropped = push("A", daysAgo: 11, id: "d")
        dropped.notDeliveredReason = "iOS dropped it"
        var debug = push("A", daysAgo: 12, id: "g")
        debug.isDebug = true
        XCTAssertTrue(blocked(rows, [removed, dropped, debug]).isEmpty)
        XCTAssertNotNil(blocked(rows, [push("A", daysAgo: 10)])["A"])
    }

    func testFuturePushBlocksTheSameTheme() {
        let theme = row("T")
        XCTAssertNotNil(blocked([theme], [push("T", daysAgo: -3)])["T"])
    }

    func testFailedTryWaitsSevenDays() {
        let theme = row("T")
        XCTAssertEqual(blocked([theme], [], tries: ["T": date(daysAgo: 3)])["T"], "failed try: 4 days left")
        XCTAssertNil(blocked([theme], [], tries: ["T": date(daysAgo: 7)])["T"])
    }

    func testTuningChangesTheNumbers() {
        let tuning = RepeatTuning(cooldownDays: 10, stepDays: 5, siblingDays: 3, rotationN: 3, tryCooldownDays: 2)
        let rows = [row("P"), row("A", parent: "P"), row("B", parent: "P")]
        let two = [push("P", daysAgo: 200), push("P", daysAgo: 14)]
        XCTAssertNotNil(blocked(rows, two, tuning: tuning)["P"])
        XCTAssertNil(blocked(rows, [push("P", daysAgo: 200), push("P", daysAgo: 15)], tuning: tuning)["P"])
        XCTAssertNotNil(blocked(rows, [push("A", daysAgo: 2)], tuning: tuning)["B"])
        XCTAssertNil(blocked(rows, [push("A", daysAgo: 3)], tuning: tuning)["B"])
        XCTAssertNotNil(blocked(rows, [], tries: ["B": date(daysAgo: 1)], tuning: tuning)["B"])
        XCTAssertNil(blocked(rows, [], tries: ["B": date(daysAgo: 2)], tuning: tuning)["B"])
    }

    func testTryStoreRoundTrips() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("tries.json")
        let store = ThemeTryStore(file: file)
        XCTAssertTrue(store.load().isEmpty)
        try store.record("A", at: date(daysAgo: 2))
        try store.record("B", at: date(daysAgo: 1))
        try store.record("A", at: date(daysAgo: 0))
        XCTAssertEqual(store.load(), ["A": date(daysAgo: 0), "B": date(daysAgo: 1)])
        try store.clear()
        XCTAssertTrue(store.load().isEmpty)
    }
}
