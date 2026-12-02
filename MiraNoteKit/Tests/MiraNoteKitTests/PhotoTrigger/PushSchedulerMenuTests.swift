import XCTest
@testable import MiraNoteKit

/// The story's "..." menu and what the user did with a push.
final class PushSchedulerMenuTests: PushSchedulerTestCase {
    /// One more food group past the seven, for refills.
    private func addSpare(_ prefix: String = "g7", daysAgo: Double = 10) {
        library.add(prefix, start: start.addingTimeInterval(-daysAgo * 86_400 - 6 * 3600), count: 3)
    }

    func testMenuDayCancelsAndRefills() async throws {
        addSpare()
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let target = try XCTUnwrap(active.first { $0.belongsTo == day("g2") })
        await scheduler.menu(.notThisDay, pushId: target.pushId)
        let entry = try XCTUnwrap(ledger.load().first { $0.pushId == target.pushId })
        XCTAssertEqual(entry.removedReason, .menuDay)
        XCTAssertEqual(entry.menuAction, .notThisDay)
        XCTAssertNotNil(entry.menuActionAt)
        XCTAssertTrue(notifier.removedPending.contains(target.identifier))
        XCTAssertNotNil(preferences.load().blockedDays[day("g2")])
        XCTAssertFalse(activeDays.contains(day("g2")))
        XCTAssertEqual(active.count, 7, "the gap is filled at once")
        XCTAssertTrue(activeDays.contains(day("g7")))
        XCTAssertEqual(log.runs().first?.trigger, "menu")
    }

    /// Decision 8: an install whose gate is closed keeps the choice and takes
    /// back what it rules out, but never reruns (no photos leave the phone).
    func testMenuWithoutReplanSavesAndTakesBackButDoesNotRun() async throws {
        addSpare()
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let runs = log.runs().count
        let submitted = client.submitted.count
        let scheduled = notifier.scheduled.count
        let target = try XCTUnwrap(active.first { $0.belongsTo == day("g2") })
        clock.advance(2 * 3600)
        await scheduler.menu(.notThisDay, pushId: target.pushId, replan: false)
        let entry = try XCTUnwrap(ledger.load().first { $0.pushId == target.pushId })
        XCTAssertEqual(entry.removedReason, .menuDay)
        XCTAssertEqual(entry.menuAction, .notThisDay)
        XCTAssertTrue(notifier.removedPending.contains(target.identifier))
        XCTAssertNotNil(preferences.load().blockedDays[day("g2")])
        XCTAssertEqual(log.runs().count, runs, "no run")
        XCTAssertEqual(client.submitted.count, submitted, "nothing sent to the backend")
        XCTAssertEqual(notifier.scheduled.count, scheduled, "nothing scheduled")
        XCTAssertEqual(active.count, 6, "the gap stays")
    }

    /// An App Store install over a TestFlight one: every pending push of ours
    /// is taken back (ledger marked), other apps' requests stay.
    func testTakeBackEveryPendingPush() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        _ = await scheduler.previewNext()
        let before = active
        XCTAssertEqual(before.count, 7)
        notifier.pendingIds.insert("other.x")
        await scheduler.turnOff(.appStore)
        XCTAssertTrue(active.isEmpty)
        let entries = ledger.load()
        for entry in before {
            XCTAssertEqual(entries.first { $0.pushId == entry.pushId }?.removedReason, .appStore)
        }
        XCTAssertEqual(notifier.pendingIds, ["other.x"], "the debug copy goes too; others' requests stay")
        XCTAssertFalse(notifier.removedPending.contains("other.x"))
    }

    /// The tester turned the trigger off while a run was planning: the run
    /// writes nothing after the take-back, so no push turns up later.
    func testTakeBackStopsTheRunInFlight() async throws {
        let scheduler = makeScheduler()
        // While the run schedules its first night.
        notifier.onSchedule = { await scheduler.turnOff(.optedOut) }
        await scheduler.appBecameActive()
        XCTAssertFalse(notifier.scheduled.isEmpty, "the run had started scheduling")
        XCTAssertTrue(active.isEmpty, "nothing stays scheduled after the take-back")
        XCTAssertTrue(notifier.pendingIds.filter(PushIdentifier.isOurs).isEmpty)
        let running = await scheduler.isRunning
        XCTAssertFalse(running, "no rerun follows")
    }

    /// Off, no return to the front plans; on again within the hour, the next
    /// return plans the nights at once (the hourly gate does not hold it).
    func testTurnedOffNothingRunsUntilTurnedOn() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(active.count, 7)
        await scheduler.turnOff(.optedOut)
        XCTAssertTrue(active.isEmpty)
        let runs = log.runs().count
        await scheduler.appBecameActive()
        XCTAssertEqual(log.runs().count, runs, "off: no run")
        XCTAssertTrue(active.isEmpty)
        await scheduler.turnOn()
        await scheduler.appBecameActive()
        XCTAssertEqual(active.count, 7, "on again: planned without waiting out the hour")
    }

    /// Off while the photos are being read for upload: none is sent.
    func testTurnOffCancelsUploadsNotYetSent() async throws {
        let scheduler = makeScheduler()
        let gate = TurnOffGate { await scheduler.turnOff(.optedOut) }
        library.beforeUpload = { await gate.pass() }
        await scheduler.appBecameActive()
        let turnedOff = await gate.done
        XCTAssertTrue(turnedOff, "the run reached the uploads")
        XCTAssertTrue(client.submitted.isEmpty, "nothing reached the backend")
        XCTAssertTrue(active.isEmpty)
    }

    func testTurnedOffTheDebugPressReadsNothing() async throws {
        let scheduler = makeScheduler()
        await scheduler.turnOff(.optedOut)
        var steps: [TriggerProgress] = []
        for await step in await scheduler.tryOutside() { steps.append(step) }
        XCTAssertTrue(steps.isEmpty)
        XCTAssertTrue(client.submitted.isEmpty)
    }

    func testTurnOffWithNothingRunWritesNothing() async throws {
        let scheduler = makeScheduler()
        await scheduler.turnOff(.appStore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("state.json").path),
                       "an install that never ran keeps no state file")
    }

    func testTurnOffStopsTheDebugPressInFlight() async throws {
        let scheduler = makeScheduler()
        let gate = TurnOffGate { await scheduler.turnOff(.optedOut) }
        library.beforeUpload = { await gate.pass() }
        for await _ in await scheduler.tryOutside() {}
        let turnedOff = await gate.done
        XCTAssertTrue(turnedOff, "the press reached the uploads")
        XCTAssertTrue(client.submitted.isEmpty, "no group of the press reached the backend")
    }

    func testTurnOffClearsDeliveredPushes() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let ours = Set(ledger.load().map(\.identifier))
        await scheduler.turnOff(.optedOut)
        XCTAssertTrue(ours.isSubset(of: Set(notifier.removedDelivered)), "Notification Center is cleared too")
    }

    func testMenuBucketCancelsAndRefills() async throws {
        analyzer.labels = ["g2": "animal", "g4": "animal"]
        addSpare()
        addSpare("g8", daysAgo: 11)
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let animals = active.filter { $0.bucket == .animal }
        XCTAssertEqual(animals.count, 2)
        await scheduler.menu(.fewerLikeThis, pushId: animals[0].pushId)
        let entries = ledger.load()
        for animal in animals {
            XCTAssertEqual(entries.first { $0.pushId == animal.pushId }?.removedReason, .menuBucket)
        }
        XCTAssertNotNil(preferences.load().fewer[.animal])
        XCTAssertFalse(active.contains { $0.bucket == .animal }, "the bucket cools down for 30 days")
        XCTAssertEqual(active.count, 7)
    }

    /// A record saved before phase 2: no ledger row, no bucket id, no
    /// belongs-to day -- only the memory's own date.
    private func saveOldRecord(date: String) throws -> String {
        let base = TriggerMemoryTests.memory(ids: ["P1", "P2", "P3"], peak: "P2")
        let memory = TriggerMemory(id: "old", date: date, daypart: base.daypart, push: base.push, story: base.story,
                                   ending: base.ending)
        let record = PushRecord(pushId: "old-push", memory: memory, photoIds: [:], createdAt: start, rank: 1,
                                score: 0.5, bucket: "food")
        try records.save(record)
        return record.pushId
    }

    func testMenuDayOnAnOldRecordUsesTheMemoryDate() async throws {
        addSpare()
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        XCTAssertTrue(activeDays.contains(day("g2")))
        let pushId = try saveOldRecord(date: day("g2"))
        await scheduler.menu(.notThisDay, pushId: pushId)
        XCTAssertNotNil(preferences.load().blockedDays[day("g2")], "the memory's day is blocked")
        XCTAssertFalse(activeDays.contains(day("g2")), "its scheduled push is taken back")
        XCTAssertEqual(active.count, 7, "and the night refilled")
    }

    func testMenuFewerOnAnOldRecordDoesNothing() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let before = active
        let pushId = try saveOldRecord(date: day("g2"))
        await scheduler.menu(.fewerLikeThis, pushId: pushId)
        XCTAssertTrue(preferences.load().fewer.isEmpty, "no bucket to cool down")
        XCTAssertEqual(active, before)
    }

    func testMenuDayOnAnOldRecordWithABadDateDoesNothing() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let pushId = try saveOldRecord(date: "Nov 1")
        await scheduler.menu(.notThisDay, pushId: pushId)
        XCTAssertTrue(preferences.load().blockedDays.isEmpty)
    }

    func testMenuFromDebugPushStillApplies() async throws {
        addSpare()
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let tonight = try XCTUnwrap(active.first)
        let preview = await scheduler.previewNext()
        XCTAssertEqual(preview, .scheduled(slotDay: "2025-10-31"))
        let debug = try XCTUnwrap(ledger.load().first(where: \.isDebug))
        await scheduler.menu(.notThisDay, pushId: debug.pushId)
        XCTAssertNotNil(preferences.load().blockedDays[tonight.belongsTo])
        XCTAssertEqual(ledger.load().first { $0.pushId == tonight.pushId }?.removedReason, .menuDay)
        XCTAssertEqual(ledger.load().first { $0.pushId == debug.pushId }?.menuAction, .notThisDay)
        XCTAssertFalse(activeDays.contains(tonight.belongsTo))
    }

    /// D5: "Fewer like this" on a debug push still applies.
    func testFewerLikeThisFromDebugPushStillApplies() async throws {
        analyzer.labels = ["g0": "animal"]
        addSpare()
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let tonight = try XCTUnwrap(active.first)
        XCTAssertEqual(tonight.bucket, .animal)
        let preview = await scheduler.previewNext()
        XCTAssertEqual(preview, .scheduled(slotDay: "2025-10-31"))
        let debug = try XCTUnwrap(ledger.load().first(where: \.isDebug))
        XCTAssertEqual(debug.bucket, .animal)
        await scheduler.menu(.fewerLikeThis, pushId: debug.pushId)
        XCTAssertNotNil(preferences.load().fewer[.animal])
        XCTAssertEqual(ledger.load().first { $0.pushId == debug.pushId }?.menuAction, .fewerLikeThis)
        XCTAssertEqual(ledger.load().first { $0.pushId == tonight.pushId }?.removedReason, .menuBucket)
        XCTAssertTrue(notifier.removedPending.contains(tonight.identifier))
        XCTAssertFalse(active.contains { $0.bucket == .animal })
    }

    func testFewerLikeThisIsIgnoredForOther() async throws {
        analyzer.labels = ["g0": "art"]
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let other = try XCTUnwrap(active.first { $0.bucket == .other })
        await scheduler.menu(.fewerLikeThis, pushId: other.pushId)
        XCTAssertEqual(preferences.load(), PushPreferences())
        XCTAssertTrue(active.contains(other))
        XCTAssertEqual(log.runs().count, 1)
    }

    /// E6: opening, finishing and making a page only go in the ledger.
    func testNoAutomaticLearning() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let tonight = try XCTUnwrap(active.first)
        clock.now = tonight.scheduledFor.addingTimeInterval(120)
        await scheduler.markOpened(tonight.pushId)
        await scheduler.markStoryFinished(tonight.pushId)
        await scheduler.markMadePage(tonight.pushId, pageId: UUID())
        let second = try XCTUnwrap(active.first)
        clock.now = second.scheduledFor.addingTimeInterval(LedgerReconciler.openWindow + 60)
        notifier.pendingIds = []
        await scheduler.appBecameActive()
        XCTAssertEqual(preferences.load(), PushPreferences())
        XCTAssertTrue(ledger.load().contains(where: \.notOpened), "skipped: only the ledger knows")
        XCTAssertTrue(active.allSatisfy { $0.score.multiplier == 1.0 })
        let entry = try XCTUnwrap(ledger.load().first { $0.pushId == tonight.pushId })
        XCTAssertNotNil(entry.openedAt)
        XCTAssertNotNil(entry.storyFinishedAt)
        XCTAssertNotNil(entry.madePageAt)
    }

    func testDeliveredUnopenedAfterTwoDaysIsCleared() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let tonight = try XCTUnwrap(active.first)
        clock.now = tonight.scheduledFor.addingTimeInterval(LedgerReconciler.openWindow + 60)
        notifier.pendingIds.remove(tonight.identifier)
        await scheduler.appBecameActive()
        XCTAssertTrue(notifier.removedDelivered.contains(tonight.identifier))
        let entry = try XCTUnwrap(ledger.load().first { $0.pushId == tonight.pushId })
        XCTAssertEqual(entry.deliveredAt, tonight.scheduledFor)
        XCTAssertTrue(entry.notOpened)
    }
}

/// The first upload turns the scheduler off; every upload waits for that.
private actor TurnOffGate {
    private let turnOff: @Sendable () async -> Void
    private var started = false
    private(set) var done = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ turnOff: @escaping @Sendable () async -> Void) { self.turnOff = turnOff }

    func pass() async {
        if done { return }
        if started { return await withCheckedContinuation { waiting.append($0) } }
        started = true
        await turnOff()
        done = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

extension PushSchedulerMenuTests {
    /// A kept push remembers the page it made. Autosave and Save of the
    /// same draft mark the same page; a page kept again from the push (its
    /// first page deleted, so the story played again) takes the first
    /// one's place, so the push opens the page that is on the shelf. When
    /// a page was first made stays as it was.
    func testAKeptPushRemembersTheLatestPageItMade() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let tonight = try XCTUnwrap(active.first)
        let first = UUID(), again = UUID()
        let before = await scheduler.madePage(of: tonight.pushId)
        XCTAssertNil(before)
        await scheduler.markMadePage(tonight.pushId, pageId: first)
        await scheduler.markMadePage(tonight.pushId, pageId: first)
        let made = await scheduler.madePage(of: tonight.pushId)
        XCTAssertEqual(made, first)
        let madeAt = ledger.load().first { $0.pushId == tonight.pushId }?.madePageAt
        XCTAssertNotNil(madeAt)
        clock.now = clock.now.addingTimeInterval(3600)
        await scheduler.markMadePage(tonight.pushId, pageId: again)
        let remade = await scheduler.madePage(of: tonight.pushId)
        XCTAssertEqual(remade, again, "the page kept again is the one the push opens")
        XCTAssertEqual(ledger.load().first { $0.pushId == tonight.pushId }?.madePageAt, madeAt,
                       "when a page was first made stays")
    }

    /// A ledger written before pages were remembered still reads, with no
    /// page for its pushes.
    func testALedgerRowWithoutAPageStillDecodes() async throws {
        let scheduler = makeScheduler()
        await scheduler.appBecameActive()
        let tonight = try XCTUnwrap(active.first)
        await scheduler.markMadePage(tonight.pushId, pageId: UUID())
        let entry = try XCTUnwrap(ledger.load().first { $0.pushId == tonight.pushId })
        var row = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        XCTAssertNotNil(row.removeValue(forKey: "madePageId"))
        let old = try JSONDecoder().decode(LedgerEntry.self, from: JSONSerialization.data(withJSONObject: row))
        XCTAssertNil(old.madePageId)
        XCTAssertNotNil(old.madePageAt)
    }
}
