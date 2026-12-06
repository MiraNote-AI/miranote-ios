import XCTest
@testable import MiraNoteKit

/// What the debug page reads about the repeat plan (Task 12): the tuning,
/// the rotation count, the next repeat turn and each theme's cooldown.
final class PushSchedulerRepeatSnapshotTests: PushSchedulerThemeCase {
    func testSnapshotCarriesRotationNextTurnAndTuning() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(2)
        var tuning = RepeatTuning.standard
        tuning.rotationN = 4
        try repeatTuning.save(tuning)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let snapshot = await scheduler.snapshot()
        let plan = try XCTUnwrap(snapshot.repeatPlan)
        XCTAssertEqual(plan.tuning, tuning)
        XCTAssertEqual(plan.lifeSinceRepeat, 2)
        XCTAssertEqual(plan.nextTurnDay, slotDay(slots[2]), "two more life nights, then the turn")
        XCTAssertEqual(plan.cooldownDay, slotDay(slots[0]))
        XCTAssertEqual(plan.cooldowns["big"], "cooldown: 62 days left", "the turn two nights on rests it")
    }

    func testSnapshotListsCooldownReasonsAtTonightsSlot() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(activeRepeat.count, 1)
        let snapshot = await scheduler.snapshot()
        let plan = try XCTUnwrap(snapshot.repeatPlan)
        XCTAssertEqual(plan.nextTurnDay, slotDay(slots[0]), "tonight holds the repeat push")
        XCTAssertEqual(plan.cooldowns["big"], "cooldown: 60 days left")
    }

    func testSnapshotHasNoRepeatPlanWithoutThemes() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let snapshot = await scheduler.snapshot()
        XCTAssertNil(snapshot.repeatPlan)
    }

    /// Carry-over from Task 7: night 1 is a repeat night, so the life walk's
    /// first slot is night 2; the debug page still shows night 1's score.
    func testFragmentReportIsScoredAtTheFirstOfTheSevenNights() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(activeRepeat.map(\.scheduledFor), [slots[0]])
        let report = try XCTUnwrap(lastRun.load())
        let last = await scheduler.lastRanking
        let ranking = try XCTUnwrap(last)
        let fragment = try XCTUnwrap(ranking.fragments.first)
        let key = ComposeMeta.groupKey(fragment)
        let shown = try XCTUnwrap(report.fragments.first { $0.groupKey == key })
        let bucket = FragmentScorer.bucket(of: fragment, analyses: ranking.analyses)
        let expected = FragmentScorer.score(
            fragment, analyses: ranking.analyses, library: ranking.library, at: slots[0], calendar: zone.calendar,
            pastLocations: ranking.pastLocations, bucket: bucket, multiplier: 1.0)
        XCTAssertEqual(shown.score, expected)
    }
}
