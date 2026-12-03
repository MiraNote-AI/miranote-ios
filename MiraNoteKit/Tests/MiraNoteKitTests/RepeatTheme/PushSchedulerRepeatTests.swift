import XCTest
@testable import MiraNoteKit

/// The repeat pass of every scheduling run (spec J1, J3, J4, I4, I5, K2):
/// after `n` life pushes the next night is a repeat turn; a passing theme
/// takes it, else the night stays a life night and the turn stays owed.
final class PushSchedulerRepeatTests: PushSchedulerThemeCase {
    // MARK: - Life plan unchanged (Review Focus 1)

    private struct Outcome: Equatable {
        let rows: [LedgerEntry]
        let memories: [TriggerMemory]
        let photoIds: [[String: String]]
        let at: [DateComponents?]
        let relevance: [Double]
        let runs: [ScheduleRun]
    }

    private func outcome() -> Outcome {
        Outcome(rows: ledger.load().map {
                    var row = $0
                    row.pushId = ""
                    row.identifier = ""
                    return row
                },
                memories: notifier.scheduled.map(\.memory), photoIds: notifier.scheduled.map(\.photoIds),
                at: notifier.scheduledAt, relevance: notifier.scheduledRelevance,
                runs: log.runs().map {
                    var run = $0
                    run.repeatNights = nil
                    return run
                })
    }

    func testNoEligibleThemeLeavesLifePlanUnchanged() async throws {
        let ids = try seed("t", days: Array(10...19))
        await makeScheduler().appBecameActive()
        let without = outcome()
        XCTAssertNil(log.runs().first?.repeatNights, "no engine: no repeat pass")
        XCTAssertEqual(without.rows.count, 7)

        try freshStores()
        try themeLibrary.save([big("short", name: "Short", members: Array(ids.prefix(4))),
                               big("blocked", name: "Scale", members: ids, status: .blocked)])
        await scheduler().appBecameActive()
        XCTAssertEqual(outcome(), without, "the same rows, notifications and log")
        XCTAssertEqual(log.runs().first?.repeatNights ?? [], [])
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty)
        XCTAssertTrue(client.repeatMetas.isEmpty)
        XCTAssertTrue(themeTries.load().isEmpty)
    }

    // MARK: - The rotation (J1)

    func testFourthPushIsRepeatTheme() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        await scheduler().appBecameActive()
        XCTAssertEqual(nightModes, [true, false, false, false, false, false, false],
                       "three life pushes delivered: tonight is the repeat turn")
        XCTAssertEqual(row(on: slots[0])?.themeId, "big")
        XCTAssertEqual(log.runs().first?.repeatNights,
                       [ScheduleRun.RepeatNight(slotDay: slotDay(slots[0]), outcome: .scheduled, themeName: "Dinner",
                                                tries: [], calls: 1)])

        try freshStores()
        await scheduler().appBecameActive()
        XCTAssertEqual(nightModes, [false, false, false, true, false, false, false],
                       "none delivered: the fourth night, after three planned life nights")
        XCTAssertEqual(log.runs().first?.scheduledDays, slots.map(slotDay), "every night is scheduled")
    }

    // MARK: - Owed turns and the life plan (J3)

    func testOwedTurnReplacesNextLifeRowOverAnHourAway() async throws {
        let ids = try seed("t", days: Array(10...19))
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7), "no theme yet: seven life nights")
        let fourth = try XCTUnwrap(row(on: slots[3]))

        try themeLibrary.save([big(members: ids)])
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, [false, false, false, true, false, false, false])
        let taken = try XCTUnwrap(ledger.load().first { $0.pushId == fourth.pushId })
        XCTAssertEqual(taken.removedReason, .replaced)
        XCTAssertTrue(notifier.removedPending.contains(fourth.identifier))
        let life = active.filter { !$0.isRepeat }
        XCTAssertEqual(life.count, 6)
        XCTAssertEqual(Set(life.map(\.groupKey)).count, 6, "a group is planned once")
        if let moved = life.first(where: { $0.groupKey == fourth.groupKey }) {
            XCTAssertGreaterThan(moved.scheduledFor, slots[3], "planned again on a later night")
        }
    }

    func testLockedLifeRowStaysAndTurnMovesOn() async throws {
        let ids = try seed("t", days: Array(10...19))
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        let nights = slots
        let tonight = try XCTUnwrap(row(on: nights[0]))
        let second = try XCTUnwrap(row(on: nights[1]))

        try themeLibrary.save([big(members: ids)])
        clock.now = nights[0].addingTimeInterval(-45 * 60)
        await scheduler.appBecameActive()
        XCTAssertEqual(row(on: nights[0])?.pushId, tonight.pushId, "tonight's push fires within the hour: it stays")
        XCTAssertEqual(row(on: nights[1])?.isRepeat, true, "the turn moves on to the next night")
        XCTAssertEqual(ledger.load().first { $0.pushId == second.pushId }?.removedReason, .replaced)
        XCTAssertEqual(activeRepeat.count, 1)
    }

    func testExistingRepeatRowKeptOnReplan() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let first = try XCTUnwrap(activeRepeat.first)
        XCTAssertEqual(rounds.roundTwoRequests.count, 1)

        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(activeRepeat, [first], "the same push stays")
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "no round-2 call for a night already held")
        XCTAssertEqual(client.repeatMetas.count, 1)
        XCTAssertEqual(nightModes, [false, false, false, true, false, false, false])
        XCTAssertEqual(log.runs().first?.repeatNights,
                       [ScheduleRun.RepeatNight(slotDay: slotDay(slots[3]), outcome: .kept, themeName: "Dinner",
                                                tries: [], calls: 0)])
    }

    /// Old data with a repeat and a life push on one night: one push a night.
    func testNightWithRepeatAndLifePushKeepsOne() async throws {
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let nights = slots
        let second = try XCTUnwrap(row(on: nights[1]))
        let tonight = try XCTUnwrap(row(on: nights[0]))
        try ledger.save(ledger.load() + [oldRepeat("R1", at: nights[1])])

        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(ledger.load().first { $0.pushId == second.pushId }?.removedReason, .replaced,
                       "the life push makes way")
        XCTAssertTrue(notifier.removedPending.contains(second.identifier))
        XCTAssertEqual(active.filter { zone.calendar.isDate($0.scheduledFor, inSameDayAs: nights[1]) }.map(\.pushId),
                       ["R1"])

        try ledger.save(ledger.load() + [oldRepeat("R0", at: nights[0])])
        clock.now = nights[0].addingTimeInterval(-45 * 60)
        await scheduler.appBecameActive()
        XCTAssertEqual(ledger.load().first { $0.pushId == "R0" }?.removedReason, .replaced,
                       "tonight's life push fires within the hour: the repeat push makes way")
        XCTAssertEqual(active.filter { zone.calendar.isDate($0.scheduledFor, inSameDayAs: nights[0]) }.map(\.pushId),
                       [tonight.pushId])
    }

    // MARK: - Photos of standing repeat pushes (J4)

    func testScheduledPhotosAreOccupiedAndFreedWhenTakenBack() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big("a-dinner", name: "Dinner", members: ids),
                               big("b-lunch", name: "Lunch", members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        // Night 1 is Dinner's; night 5 is a turn again, and Lunch has only the 3 photos Dinner did not show.
        XCTAssertEqual(nightModes, [true, false, false, false, false, false, false])
        let dinner = try XCTUnwrap(activeRepeat.first)
        XCTAssertEqual(dinner.themeId, "a-dinner")
        XCTAssertEqual(dinner.photoIds.count, 7)
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["Dinner"], "Lunch is under five days")

        try ledger.update(dinner.pushId) {
            $0.removedReason = .menuTheme
            $0.removedAt = self.clock.now
        }
        try themeLibrary.save([big("a-dinner", name: "Dinner", members: ids, status: .blocked),
                               big("b-lunch", name: "Lunch", members: ids)])
        clock.advance(3600)
        await scheduler.appBecameActive()
        let lunch = try XCTUnwrap(activeRepeat.first)
        XCTAssertEqual(lunch.themeId, "b-lunch")
        XCTAssertEqual(rounds.roundTwoRequests.last?.photos.count, 10, "Dinner's photos are free again")
        XCTAssertFalse(Set(lunch.photoIds).isDisjoint(with: dinner.photoIds))
    }

    func testLaterTurnComparesWithThemeScheduledEarlierInTheRun() async throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        try deliveredLife(3)
        await scheduler().appBecameActive()
        XCTAssertEqual(nightModes, [true, false, false, false, true, false, false])
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First", "Second"])
        XCTAssertEqual(rounds.roundTwoRequests.map(\.pushed), [[], ["First"]],
                       "night 5's round 2 knows night 1's theme")
    }
}

/// A repeat turn's push and the turns that find nothing (spec K2, I4, I5).
final class PushSchedulerRepeatTurnTests: PushSchedulerThemeCase {
    // MARK: - What the row keeps (K2)

    func testRepeatRowCarriesScoreTriesAndUsage() async throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        similar(for: ["First"])
        await scheduler().appBecameActive()

        let row = try XCTUnwrap(activeRepeat.first)
        XCTAssertEqual(row.scheduledFor, slots[3])
        XCTAssertEqual(row.themeId, "second")
        XCTAssertEqual(row.themeName, "Second")
        XCTAssertEqual(row.mode, RepeatComposeMeta.mode)
        XCTAssertFalse(row.isDebug)
        XCTAssertEqual(row.bucket, .other)
        XCTAssertEqual(row.score, PushScheduler.themeScore)
        XCTAssertEqual(row.roundTwoCalls, 2)
        XCTAssertEqual(row.roundUsages, [FakeRoundClient.usage, FakeRoundClient.usage])
        XCTAssertEqual(row.roundTwoTries, ["First: too like Scale (same)"])
        let score = try XCTUnwrap(row.themeScore)
        XCTAssertEqual(score.days, 8.0 / 20 * 0.25, accuracy: 1e-9)
        XCTAssertFalse(score.frozen)

        let record = try XCTUnwrap(records.load(row.pushId))
        let shown = (1...record.photoIds.count).compactMap { record.photoIds["P\($0)"] }
        XCTAssertEqual(row.photoIds, shown, "the photos shown, P1 first")
        XCTAssertEqual(row.belongsTo, PushPhotoPicker.day(try XCTUnwrap(library.assetsList.first {
            $0.id == shown.last
        }?.takenAt), calendar: zone.calendar))
        XCTAssertEqual(record.mode, RepeatComposeMeta.mode)
        XCTAssertEqual(record.themeId, "second")
        XCTAssertEqual(record.themeScore, row.themeScore)
        XCTAssertEqual(record.isDebug, false)

        let index = try XCTUnwrap(notifier.scheduledIdentifiers.firstIndex(of: row.identifier))
        XCTAssertEqual(notifier.scheduledRelevance[index], 0.5)
        XCTAssertEqual(notifier.scheduledAt[index],
                       zone.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: slots[3]))
        XCTAssertEqual(Set(themeTries.load().keys), ["first"], "the theme found alike rests")
        XCTAssertEqual(log.runs().first?.repeatNights?.first?.tries, ["First: too like Scale (same)"])
        XCTAssertEqual(log.runs().first?.repeatNights?.first?.calls, 2)
    }

    // MARK: - Turns that find nothing (I4, I5)

    /// Review Focus 4: the backend down during a repeat turn.
    func testRoundTwoUnreachableFallsBackToLifeWithoutCooldown() async throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        try deliveredLife(3)
        rounds.roundTwoErrors = [ThemeRoundError.unreachable]
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7), "every night a life push")
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First"], "no more round-2 calls this run")
        XCTAssertTrue(themeTries.load().isEmpty, "no theme cooled down")
        XCTAssertEqual(log.runs().first?.repeatNights,
                       [ScheduleRun.RepeatNight(slotDay: slotDay(slots[0]), outcome: .unavailable, themeName: nil,
                                                tries: ["First: round 2 call failed (unreachable)"], calls: 1)])

        // Three hours on, past the backoff (R14 b).
        clock.advance(PushScheduler.repeatBackoff)
        await scheduler.appBecameActive()
        // The owed turn is tonight; three life nights later, night 5 is the next turn.
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First", "First", "Second"],
                       "the turn is still owed, and First was not cooled down")
        XCTAssertEqual(row(on: slots[0])?.themeId, "first")
        XCTAssertEqual(row(on: slots[4])?.themeId, "second")
    }

    func testThreeTriesFailedNightIsLifeAndTriesCooled() async throws {
        var rows: [ThemeRow] = []
        for (prefix, count) in [("a", 12), ("b", 11), ("c", 10), ("d", 9)] {
            let ids = try seed(prefix, days: Array(10..<(10 + count)))
            rows.append(big(prefix, name: prefix.uppercased(), members: ids))
        }
        try themeLibrary.save(rows)
        try deliveredLife(3)
        similar(for: ["A", "B", "C", "D"])
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["A", "B", "C"],
                       "three calls, and the later turns of the run make none")
        XCTAssertEqual(Set(themeTries.load().keys), ["a", "b", "c"], "the untried fourth does not rest")
        let night = try XCTUnwrap(log.runs().first?.repeatNights?.first)
        XCTAssertEqual(night.outcome, .owed)
        XCTAssertEqual(night.calls, 3)
        XCTAssertEqual(night.tries.count, 3)
        XCTAssertEqual(log.runs().first?.repeatNights?.count, 1)

        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["A", "B", "C", "D"], "the cooled three wait")
    }

    /// Call A drops photos below five days (decision 8): the theme rests.
    func testComposeRejectedCoolsThemeAndNightIsLife() async throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        client.scripts[FakeClient.repeatDate] = [.rejected]
        await scheduler().appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertEqual(client.repeatMetas.count, 1)
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First"], "the later turns make no call")
        XCTAssertEqual(Set(themeTries.load().keys), ["first"])
        XCTAssertFalse(notifier.scheduled.contains { $0.mode == RepeatComposeMeta.mode })
        XCTAssertTrue(records.all().allSatisfy { $0.mode == nil })
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.owed])
    }

    func testComposeTransportFailureIsUnavailableWithoutCooldown() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        client.repeatSubmitErrors = [ComposeError.unauthorized]
        await scheduler().appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertTrue(themeTries.load().isEmpty)
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable])
    }

    /// Too few photos could be read (not downloaded): a passing failure,
    /// like a backend that cannot be reached.
    func testComposePhotosUnreadableIsUnavailableWithoutCooldown() async throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        library.unreadable = Set(first + second)
        await scheduler().appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertTrue(client.repeatMetas.isEmpty, "nothing could be sent")
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First"], "the later turns make no call")
        XCTAssertTrue(themeTries.load().isEmpty, "no theme rests")
        let night = try XCTUnwrap(log.runs().first?.repeatNights?.first)
        XCTAssertEqual(night.outcome, .unavailable)
        XCTAssertEqual(night.tries.last, "First: \(ComposeSession.unreadableMessage)")
        XCTAssertEqual(log.runs().first?.repeatNights?.count, 1)
    }
}
