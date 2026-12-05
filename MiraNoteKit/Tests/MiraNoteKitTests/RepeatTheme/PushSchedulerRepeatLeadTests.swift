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

    /// Exactly 30 minutes before tonight's repeat push it is still a planned
    /// night, counted by the walk only; one second later it is counted before
    /// the first night only. The plan stays either way.
    func testARunAtTheEdgeOfTheLeadTimeKeepsThePlan() async throws {
        let scheduler = try await repeatTonightThenLife()
        let before = nightModes
        let nights = slots
        clock.now = nights[0].addingTimeInterval(-PushSlots.leadTime)
        await scheduler.appBecameActive()
        XCTAssertEqual(log.runs().count, 2)
        XCTAssertEqual(nightModes, before, "at 30 minutes: the plan stays")
        clock.now = nights[0].addingTimeInterval(-PushSlots.leadTime + 1)
        await scheduler.request(.menu)
        XCTAssertEqual(log.runs().count, 3)
        XCTAssertEqual(Array(nightModes.prefix(5)), Array(before.prefix(5)), "one second later: the plan stays")
    }

    /// Tonight's repeat push taken back inside the half hour (its theme
    /// blocked) no longer counts: tomorrow takes the owed turn.
    func testTonightsRepeatPushTakenBackInsideTheLeadTimeNoLongerCounts() async throws {
        let scheduler = try await repeatTonightThenLife()
        let nights = slots
        let tonight = try XCTUnwrap(row(on: nights[0]))
        clock.now = nights[0].addingTimeInterval(-20 * 60)
        await (await scheduler.blockTheme(try XCTUnwrap(tonight.themeId)))?.value
        XCTAssertEqual(log.runs().count, 2, "the block's replan ran")
        XCTAssertEqual(ledger.load().first { $0.pushId == tonight.pushId }?.removedReason, .menuTheme)
        XCTAssertEqual(row(on: nights[1])?.isRepeat, true, "tomorrow takes the owed turn; got \(modes)")
    }

    /// The zone moves west while the app stays in front; the next run comes
    /// from a menu choice, so tonight's push keeps its old instant: 21:00
    /// Chicago = 19:00 Los Angeles, before tonight's 21:00 slot on the same
    /// day. The walk counts it as tonight's night; it is not counted again
    /// as a push before the first night.
    func testAZoneChangeWestCountsTonightsMovedLifePushOnce() async throws {
        try threeThemes()
        try deliveredLife(2)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(modes, "LRLLLRL", "two life delivered: tonight life, tomorrow repeat")

        zone.zone = TimeZone(identifier: "America/Los_Angeles")!
        clock.advance(3600)
        await scheduler.request(.menu)
        XCTAssertEqual(log.runs().count, 2)
        XCTAssertFalse(modes.hasPrefix("RR"), "got \(modes), round-2 calls \(rounds.roundTwoRequests.count)")
    }

    /// As above, with tonight's moved push firing within the hour, so the
    /// life plan keeps it at 19:00 local and nothing replaces it.
    func testAZoneChangeWestCountsTonightsKeptLifePushOnce() async throws {
        try deliveredLife(1)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(modes, "LLLLLLL", "no theme yet")
        try threeThemes()

        zone.zone = TimeZone(identifier: "America/Los_Angeles")!
        // 18:30 in Los Angeles: tonight's push (21:00 Chicago = 19:00 here) fires in 30 min.
        clock.now = slots[0].addingTimeInterval(-150 * 60)
        await scheduler.request(.menu)
        XCTAssertEqual(log.runs().count, 2)
        XCTAssertFalse(active[0].isRepeat, "tonight's push stays")
        // Delivered 1, tonight 2nd, Saturday 3rd: the turn is Sunday.
        XCTAssertEqual(modes, "LLRLLLR", "tonight's push is the second life push, counted once; got \(modes)")
        let snapshot = await scheduler.snapshot()
        let plan = try XCTUnwrap(snapshot.repeatPlan)
        XCTAssertEqual(plan.lifeSinceRepeat, 1, "the plan counts tonight's push as its first night only")
        XCTAssertEqual(plan.nextTurnDay, slotDay(slots[2]))
    }

    private var modes: String { nightModes.map { $0 ? "R" : "L" }.joined() }

    private func threeThemes() throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(30...41))
        let third = try seed("t", days: Array(50...61))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second),
                               big("third", name: "Third", members: third)])
    }

    /// Three life pushes delivered, three themes: the 11:00 run makes
    /// tonight a repeat push, three life nights, then the next repeat push.
    private func repeatTonightThenLife() async throws -> PushScheduler {
        try threeThemes()
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(Array(nightModes.prefix(5)), [true, false, false, false, true])
        return scheduler
    }
}
