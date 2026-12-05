import XCTest
@testable import MiraNoteKit

final class RepeatRotationTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 20_000 * 86_400)

    private func at(_ day: Int) -> Date { base.addingTimeInterval(Double(day) * 86_400) }

    /// A delivered row on `day`; `repeatTheme` makes it a repeat push.
    private func row(_ id: String, day: Int, repeatTheme: Bool = false, scheduled: Int? = nil) -> LedgerEntry {
        var entry = PushLedgerTests.entry(id, at: at(scheduled ?? day))
        entry.deliveredAt = at(day)
        if repeatTheme { entry.mode = "repeat" }
        return entry
    }

    private func life(_ count: Int, from day: Int = 0) -> [LedgerEntry] {
        (0..<count).map { row("L\(day + $0)", day: day + $0) }
    }

    func testThreeLifeThenRepeatTurn() {
        XCTAssertTrue(RepeatRotation(ledger: life(3), n: 3).isRepeatTurn)
        XCTAssertFalse(RepeatRotation(ledger: life(2), n: 3).isRepeatTurn)
    }

    func testCountsOnlyLifeRowsAfterTheLastRepeat() {
        let ledger = life(4) + [row("R", day: 4, repeatTheme: true)] + life(2, from: 5)
        let rotation = RepeatRotation(ledger: ledger, n: 3)
        XCTAssertEqual(rotation.lifeSinceRepeat, 2)
        XCTAssertFalse(rotation.isRepeatTurn)
    }

    func testOwedTurnStaysUntilFilled() {
        var rotation = RepeatRotation(ledger: life(3), n: 3)
        XCTAssertTrue(rotation.isRepeatTurn)
        rotation.record(.life)
        XCTAssertTrue(rotation.isRepeatTurn)
        rotation.record(.repeatTheme)
        XCTAssertEqual(rotation.lifeSinceRepeat, 0)
        XCTAssertFalse(rotation.isRepeatTurn)
    }

    func testEmptyNightDoesNotCount() {
        var rotation = RepeatRotation(ledger: life(2), n: 3)
        rotation.record(.empty)
        XCTAssertEqual(rotation.lifeSinceRepeat, 2)
        XCTAssertFalse(rotation.isRepeatTurn)
    }

    func testCountsByDeliveryNotScheduleOrder() {
        // The repeat row was scheduled first but delivered last, so no life row follows it.
        let ledger = [row("R", day: 5, repeatTheme: true, scheduled: 0)] + life(3, from: 1)
        let rotation = RepeatRotation(ledger: ledger.reversed(), n: 3)
        XCTAssertEqual(rotation.lifeSinceRepeat, 0)
    }

    func testDebugAndRemovedRowsIgnored() {
        var debug = row("D", day: 10); debug.isDebug = true
        var debugRepeat = row("DR", day: 11, repeatTheme: true); debugRepeat.isDebug = true
        var removed = row("X", day: 12, repeatTheme: true)
        removed.removedAt = at(12)
        removed.removedReason = .replaced
        var dropped = row("N", day: 13); dropped.notDeliveredReason = "dropped"
        var undelivered = row("U", day: 14); undelivered.deliveredAt = nil
        let rotation = RepeatRotation(ledger: life(2) + [debug, debugRepeat, removed, dropped, undelivered], n: 3)
        XCTAssertEqual(rotation.lifeSinceRepeat, 2)
    }

    /// A scheduled, not yet delivered row on `day`.
    private func pending(_ id: String, day: Int, repeatTheme: Bool = false) -> LedgerEntry {
        var entry = row(id, day: day, repeatTheme: repeatTheme)
        entry.deliveredAt = nil
        return entry
    }

    func testPendingBeforeTheFirstNightCountsAfterTheDelivered() {
        // Tonight's push, inside the lead time, is not one of the planned nights.
        let tonightRepeat = RepeatRotation(ledger: life(3) + [pending("R", day: 3, repeatTheme: true)], n: 3,
                                           pendingBefore: at(4))
        XCTAssertEqual(tonightRepeat.lifeSinceRepeat, 0, "tonight's repeat push restarts the count")
        let tonightLife = RepeatRotation(ledger: life(2) + [pending("L", day: 2)], n: 3, pendingBefore: at(4))
        XCTAssertEqual(tonightLife.lifeSinceRepeat, 3, "tonight's life push adds one")
        XCTAssertTrue(tonightLife.isRepeatTurn)
        // Pending rows come after every delivered one, in scheduled order: R (day 1), L (day 2), L (day 3)
        // gives 2; the input order or its reverse would end on the repeat row's other side (1).
        let ledger = [pending("L3", day: 3), pending("R", day: 1, repeatTheme: true), pending("L2", day: 2),
                      row("R0", day: 9, repeatTheme: true)]
        XCTAssertEqual(RepeatRotation(ledger: ledger, n: 3, pendingBefore: at(4)).lifeSinceRepeat, 2)
    }

    func testPendingAtOrAfterTheFirstNightIsLeftToTheWalk() {
        let ledger = life(2) + [pending("L", day: 4), pending("R", day: 5, repeatTheme: true)]
        XCTAssertEqual(RepeatRotation(ledger: ledger, n: 3, pendingBefore: at(4)).lifeSinceRepeat, 2)
        XCTAssertEqual(RepeatRotation(ledger: ledger, n: 3).lifeSinceRepeat, 2, "no first night: delivered only")
    }

    func testPendingBeforeSkipsInactiveRowsAndCountsADeliveredRowOnce() {
        var debug = pending("D", day: 3, repeatTheme: true); debug.isDebug = true
        var removed = pending("X", day: 3, repeatTheme: true)
        removed.removedAt = at(3)
        removed.removedReason = .replaced
        var dropped = pending("N", day: 3, repeatTheme: true); dropped.notDeliveredReason = "notificationsOff"
        let delivered = row("L", day: 3)
        let ledger = life(1) + [debug, removed, dropped, delivered]
        XCTAssertEqual(RepeatRotation(ledger: ledger, n: 3, pendingBefore: at(4)).lifeSinceRepeat, 2)
    }

    func testNFromTuning() {
        var rotation = RepeatRotation(ledger: life(1), n: 1)
        XCTAssertTrue(rotation.isRepeatTurn)
        rotation.record(.repeatTheme)
        XCTAssertFalse(rotation.isRepeatTurn)
        rotation.record(.life)
        XCTAssertTrue(rotation.isRepeatTurn)
    }

    func testNBelowOneCountsAsOne() {
        XCTAssertEqual(RepeatRotation(ledger: [], n: 0).n, 1)
        XCTAssertEqual(RepeatRotation(ledger: [], n: -2).n, 1)
    }
}
