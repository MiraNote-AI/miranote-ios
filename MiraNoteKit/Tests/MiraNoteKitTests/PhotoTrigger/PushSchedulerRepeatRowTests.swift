import XCTest
@testable import MiraNoteKit

// MARK: - Repeat rows stay out of the life plan

final class PushSchedulerRepeatRowTests: PushSchedulerTestCase {
    private func repeatRow(_ id: String, day: String, photos: [String], at date: Date, bucket: PushBucket = .other,
                           delivered: Bool = true) -> LedgerEntry {
        var row = LedgerEntry(pushId: id, belongsTo: day, groupKey: "theme-\(id)", photoIds: photos, bucket: bucket,
                              place: nil, score: PushLedgerTests.score(), body: "Body", question: "Q?",
                              questionType: "zoom", scheduledFor: date)
        row.mode = RepeatComposeMeta.mode
        if delivered { row.deliveredAt = date }
        return row
    }

    func testRepeatRowDoesNotMarkItsDayPushed() async throws {
        let before = start.addingTimeInterval(-3600)
        try ledger.save([repeatRow("R", day: day("g0"), photos: ["elsewhere-1"], at: before)])
        await makeScheduler().appBecameActive()
        XCTAssertTrue(activeDays.contains(day("g0")), "the repeat push did not use up g0's day")
        XCTAssertFalse(LedgerReconciler.pushedDays(ledger.load()).contains(day("g0")))
    }

    func testRepeatPhotosDoNotBlockALifeGroup() async throws {
        let before = start.addingTimeInterval(-3600)
        try ledger.save([repeatRow("R", day: "2020-01-01", photos: ["g0-0", "g0-1", "g0-2"], at: before)])
        await makeScheduler().appBecameActive()
        XCTAssertTrue(activeDays.contains(day("g0")), "g0 still pushes: its photos were a repeat push's")
        XCTAssertTrue(LedgerReconciler.pushedPhotos(ledger.load()).isEmpty)
    }

    func testLastBucketIgnoresRepeatRows() async throws {
        analyzer.labels = ["g3": "animal"]
        var life = repeatRow("L", day: "2020-01-01", photos: [], at: start.addingTimeInterval(-7200), bucket: .food)
        life.mode = "life_fragment"
        let repeated = repeatRow("R", day: "2020-01-02", photos: [], at: start.addingTimeInterval(-3600))
        try ledger.save([life, repeated])
        await makeScheduler().appBecameActive()
        XCTAssertEqual(active.first?.bucket, .animal, "after food a non-food group goes first")
    }

    func testActiveRepeatRowDoesNotTakeALifeNight() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let slots = PushSlots.make(now: clock.now, calendar: zone.calendar)
        let second = try XCTUnwrap(active.first { zone.calendar.isDate($0.scheduledFor, inSameDayAs: slots[1]) })
        try ledger.update(second.pushId) { $0.mode = RepeatComposeMeta.mode }
        clock.advance(3600)
        await scheduler.appBecameActive()
        let entries = ledger.load()
        let kept = try XCTUnwrap(entries.first { $0.pushId == second.pushId })
        XCTAssertTrue(kept.isActive, "the planner did not replace or move the repeat row")
        let life = entries.filter { $0.isActive && !$0.isRepeat }
        XCTAssertEqual(life.count, 7, "every night, night 2 included, has a life push of its own")
        XCTAssertTrue(life.contains { zone.calendar.isDate($0.scheduledFor, inSameDayAs: slots[1]) })
    }
}
