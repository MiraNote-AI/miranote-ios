import XCTest
@testable import MiraNoteKit

/// Tonight's push under 30 minutes away (`PushSlots.leadTime`) is not one of
/// the seven planned nights and not yet delivered; the rotation still counts
/// it (J1): a repeat push restarts the count, a life push adds one.
final class PushSchedulerRepeatLeadTests: PushSchedulerThemeCase {
    func testARunInTheHalfHourBeforeTonightsRepeatPushPlansNoRepeatTomorrow() async throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(30...41))
        let third = try seed("t", days: Array(50...61))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second),
                               big("third", name: "Third", members: third)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let nights = slots
        let tonight = try XCTUnwrap(row(on: nights[0]))
        XCTAssertTrue(tonight.isRepeat, "three life pushes delivered: tonight is the repeat turn")
        let modes = nightModes

        // 20:40, twenty minutes before tonight's 21:00 push; the last run was 9 h ago.
        clock.now = nights[0].addingTimeInterval(-20 * 60)
        await scheduler.appBecameActive()
        XCTAssertEqual(log.runs().count, 2, "the second run happened")
        XCTAssertTrue(ledger.load().first { $0.pushId == tonight.pushId }?.isActive ?? false,
                      "tonight's repeat push still stands")
        let tomorrow = row(on: nights[1])
        XCTAssertFalse(tomorrow?.isRepeat ?? false,
                       "tomorrow must not be a second repeat push in a row (J1: after 3 life pushes); "
                           + "got theme \(tomorrow?.themeName ?? "-"), round-2 calls \(rounds.roundTwoRequests.count)")
        XCTAssertEqual(Array(nightModes.prefix(modes.count)), modes, "the second run keeps the first run's plan")
    }

    func testARunInTheHalfHourBeforeTonightsLifePushCountsIt() async throws {
        let ids = try seed("t", days: Array(10...21))
        try deliveredLife(2)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let nights = slots
        XCTAssertFalse(row(on: nights[0])?.isRepeat ?? true, "two life pushes delivered: tonight is the third life")

        // The theme is found during the day; the app is opened at 20:40.
        try themeLibrary.save([big(members: ids)])
        clock.now = nights[0].addingTimeInterval(-20 * 60)
        await scheduler.appBecameActive()
        XCTAssertEqual(log.runs().count, 2, "the second run happened")
        XCTAssertEqual(row(on: nights[1])?.isRepeat, true,
                       "tonight's push is the third life push: tomorrow is the repeat turn (J1); got modes "
                           + "\(nightModes.map { $0 ? "R" : "L" }.joined())")
    }

    /// The debug page lists tonight's push as its first night in the half
    /// hour, so the plan counts it there, once.
    func testThePlanCountsTonightsRepeatPushOnceInTheHalfHourBeforeIt() async throws {
        let scheduler = try await repeatTonightThenLife()
        let nights = slots
        clock.now = nights[0].addingTimeInterval(-20 * 60)
        let snapshot = await scheduler.snapshot()
        let plan = try XCTUnwrap(snapshot.repeatPlan)
        XCTAssertEqual(plan.lifeSinceRepeat, 3, "tonight's push is the plan's first night, not counted before it")
        XCTAssertEqual(plan.nextTurnDay, slotDay(nights[0]), "tonight holds the repeat push")
    }

    /// Tonight's push time has passed and no run has settled it yet: the
    /// plan counts it as delivered.
    func testThePlanCountsTonightsRepeatPushAfterItsTimeBeforeARunSettlesIt() async throws {
        let scheduler = try await repeatTonightThenLife()
        let nights = slots
        clock.now = nights[0].addingTimeInterval(10 * 60)
        let snapshot = await scheduler.snapshot()
        let plan = try XCTUnwrap(snapshot.repeatPlan)
        XCTAssertEqual(plan.lifeSinceRepeat, 0, "tonight's repeat push restarts the count")
        XCTAssertEqual(plan.nextTurnDay, slotDay(nights[4]), "three life nights, then the repeat night planned")
    }

    /// Three life pushes delivered, three themes: the 11:00 run makes
    /// tonight a repeat push, three life nights, then the next repeat push.
    private func repeatTonightThenLife() async throws -> PushScheduler {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(30...41))
        let third = try seed("t", days: Array(50...61))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second),
                               big("third", name: "Third", members: third)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(Array(nightModes.prefix(5)), [true, false, false, false, true])
        return scheduler
    }
}
