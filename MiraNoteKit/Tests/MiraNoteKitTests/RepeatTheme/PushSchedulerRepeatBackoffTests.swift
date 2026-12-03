import XCTest
@testable import MiraNoteKit

/// A repeat turn that fails (ruling R14; owner decision C, 12-02): an error
/// on the theme's request, an outage or an ended sign-in holds every repeat
/// turn back for three hours, and a push that passed but was not scheduled
/// says so.
final class PushSchedulerRepeatBackoffTests: PushSchedulerThemeCase {
    /// First ranked above Second; three life pushes delivered: tonight is a
    /// repeat turn. After `freshStores` the themes are carried over.
    private func twoThemes() throws {
        if themeLibrary.load().isEmpty {
            let first = try seed("f", days: Array(10...21))
            let second = try seed("s", days: Array(10...17))
            try themeLibrary.save([big("first", name: "First", members: first),
                                   big("second", name: "Second", members: second)])
        }
        try deliveredLife(3)
    }

    /// When the repeat work of a first run starts: after the life walk,
    /// whose one batch poll waits `pollInterval`.
    private var afterLifeWalk: Date { start.addingTimeInterval(PushScheduler.pollInterval) }

    // MARK: - An error on the theme's request (owner decision C, 12-02)

    /// A compose 400, 413 or 422 is an error, not a judgment: no theme
    /// rests, the turns are held back, and First's trouble count goes up.
    func testComposeRequestErrorHoldsBackWithoutRest() async throws {
        for error in [ComposeError.badRequest("photos refused"), .server(413), .server(422)] {
            try twoThemes()
            client.repeatPollErrors = [error]
            let scheduler = scheduler()
            await scheduler.appBecameActive()
            XCTAssertEqual(nightModes, Array(repeating: false, count: 7), "\(error)")
            XCTAssertTrue(themeTries.load().isEmpty, "\(error): no theme rests")
            XCTAssertNotNil(state.load().repeatUnavailableAt, "\(error): held back")
            XCTAssertEqual(state.load().repeatTroubles, ["first": 1], "\(error)")
            XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable], "\(error)")

            clock.advance(3600)
            await scheduler.appBecameActive()
            XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First"], "\(error): held back")
            try freshStores()
        }
    }

    /// A round-2 400 or a model error that is not a timeout is an error,
    /// not a judgment: the chain ends, no theme rests, the turns are held back.
    func testRoundTwoRequestErrorHoldsBackWithoutRest() async throws {
        let errors: [ThemeRoundError] = [.badRequest, .model(reason: "model_error", usage: FakeRoundClient.usage)]
        for error in errors {
            try twoThemes()
            rounds.roundTwoErrors = [error]
            let scheduler = scheduler()
            await scheduler.appBecameActive()
            XCTAssertEqual(nightModes, Array(repeating: false, count: 7), "\(error)")
            XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First"], "\(error): the chain ends")
            XCTAssertTrue(client.repeatMetas.isEmpty, "\(error)")
            XCTAssertTrue(themeTries.load().isEmpty, "\(error): no theme rests")
            XCTAssertEqual(state.load().repeatUnavailableAt, afterLifeWalk, "\(error): held back")
            XCTAssertEqual(state.load().repeatTroubles, ["first": 1], "\(error)")
            let night = try XCTUnwrap(log.runs().first?.repeatNights?.first)
            XCTAssertEqual(night.outcome, .unavailable, "\(error)")
            XCTAssertEqual(night.calls, 1, "\(error)")
            XCTAssertEqual(night.tries.count, 1, "\(error)")
            XCTAssertTrue(night.tries.first?.hasPrefix("First: round 2 call failed") == true, "\(error)")

            clock.advance(3600)
            await scheduler.appBecameActive()
            XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First"], "\(error): held back")
            try freshStores()
        }
    }

    // MARK: - An outage (R14 b)

    func testComposeOutageHoldsRepeatTurnsBackForThreeHours() async throws {
        try twoThemes()
        client.repeatSubmitErrors = [ComposeError.server(503)]
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertTrue(themeTries.load().isEmpty, "no theme rests")
        XCTAssertEqual(state.load().repeatUnavailableAt, afterLifeWalk)
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable])
        XCTAssertEqual(rounds.roundTwoRequests.count, 1)

        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(log.runs().count, 2, "the run ran")
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "within three hours: no round-2 call")
        XCTAssertEqual(client.repeatMetas.count, 0)
        XCTAssertEqual(log.runs().first?.repeatNights, [])
        XCTAssertEqual(active.count, 7, "the nights are life nights")
        XCTAssertEqual(state.load().repeatUnavailableAt, afterLifeWalk, "still held back")

        clock.advance(2 * 3600)
        await scheduler.appBecameActive()
        // Tonight's owed turn, then night 5's.
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First", "First", "Second"],
                       "three hours on: asked again, First not rested")
        XCTAssertEqual(row(on: slots[0])?.themeId, "first")
        XCTAssertNil(state.load().repeatUnavailableAt, "cleared once a turn schedules a push")
    }

    func testRoundTwoOutageHoldsTheFillPassBack() async throws {
        let ids = try seed("a", days: Array(10...21))
        try themeLibrary.save([big("a", name: "A", members: ids)])
        // Hidden photos form no life fragment: every night is left to the fill pass.
        library.assetsList = library.assetsList.map {
            LibraryAsset(id: $0.id, takenAt: $0.takenAt, location: $0.location, isFavorite: $0.isFavorite,
                         isEdited: $0.isEdited, isScreenshot: $0.isScreenshot, isHidden: true, isVideo: $0.isVideo,
                         originalFilename: $0.originalFilename, burstId: $0.burstId)
        }
        rounds.roundTwoErrors = [ThemeRoundError.server(503)]
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.count, 1)
        XCTAssertEqual(state.load().repeatUnavailableAt, start)

        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(log.runs().count, 2, "the run ran")
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "the fill pass is held back too")
        XCTAssertTrue(active.isEmpty)

        clock.advance(2 * 3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.count, 2)
        XCTAssertEqual(activeRepeat.map(\.themeId), ["a"])
        XCTAssertNil(state.load().repeatUnavailableAt)
    }

    /// Held back, a scheduled repeat push stays, and one that lost its photos is still taken back.
    func testHeldBackRunKeepsAndChecksScheduledRepeats() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let pushed = try XCTUnwrap(activeRepeat.first)
        try state.update { $0.repeatUnavailableAt = self.clock.now }

        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(activeRepeat.map(\.pushId), [pushed.pushId], "the held push is kept")
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.kept])

        let gone = Set(pushed.photoIds.prefix(3))
        library.assetsList.removeAll { gone.contains($0.id) }
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(ledger.load().first { $0.pushId == pushed.pushId }?.removedReason, .missing)
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "held back: the freed night is not tried again")
    }

    /// A compose 404 and a model timeout are outages, not the theme's fault.
    func testCompose404AndModelTimeoutHoldBackWithoutRest() async throws {
        for step in ["compose 404", "round 2 model timeout"] {
            try twoThemes()
            if step == "compose 404" {
                client.repeatPollErrors = [.server(404)]
            } else {
                rounds.roundTwoErrors = [ThemeRoundError.model(reason: "timeout", usage: FakeRoundClient.usage)]
            }
            let scheduler = scheduler()
            await scheduler.appBecameActive()
            XCTAssertTrue(themeTries.load().isEmpty, "\(step): no theme rests")
            let since = try XCTUnwrap(state.load().repeatUnavailableAt, step)
            // Set when the turn failed: the compose's polls took a few seconds.
            XCTAssertLessThan(since.timeIntervalSince(start), 60, step)
            let night = try XCTUnwrap(log.runs().first?.repeatNights?.first, step)
            XCTAssertEqual(night.outcome, .unavailable, step)
            XCTAssertEqual(night.calls, 1, step)
            XCTAssertEqual(client.repeatMetas.count, step == "compose 404" ? 1 : 0, step)

            clock.advance(3600)
            await scheduler.appBecameActive()
            XCTAssertEqual(rounds.roundTwoRequests.count, 1, "\(step): held back")
            try freshStores()
        }
    }

    // MARK: - The sign-in ended (R14 c)

    func testSignedOutOrUnauthorizedHoldsBackWithoutRest() async throws {
        for step in ["compose signed out", "round 2 unauthorized"] {
            try twoThemes()
            if step == "compose signed out" {
                client.repeatSubmitErrors = [AccountError.signedOut]
            } else {
                rounds.roundTwoErrors = [ThemeRoundError.unauthorized]
            }
            let scheduler = scheduler()
            await scheduler.appBecameActive()
            XCTAssertTrue(themeTries.load().isEmpty, "\(step): no theme rests")
            XCTAssertEqual(state.load().repeatUnavailableAt, afterLifeWalk, step)
            XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable], step)

            clock.advance(3600)
            await scheduler.appBecameActive()
            XCTAssertEqual(rounds.roundTwoRequests.count, 1, "\(step): held back")
            try freshStores()
        }
    }

    // MARK: - Passed, not scheduled (F2)

    func testPassedThemeTheSystemRefusedIsLoggedNotScheduled() async throws {
        try twoThemes()
        notifier.refuseSchedule = true
        await scheduler().appBecameActive()
        let night = try XCTUnwrap(log.runs().first?.repeatNights?.first)
        XCTAssertEqual(night.outcome, .notScheduled)
        XCTAssertEqual(night.themeName, "First")
        XCTAssertEqual(night.calls, 1)
        XCTAssertTrue(themeTries.load().isEmpty, "the theme passed: it does not rest")
        XCTAssertNil(state.load().repeatUnavailableAt, "not an outage")
    }

    /// The compose comes back `late` seconds after its night's slot
    /// (negative: before it): no record, no notification, no ledger row (a
    /// reconcile would mark it delivered), and the theme does not rest.
    private func composeDone(_ late: TimeInterval, file: StaticString = #filePath, line: UInt = #line) async throws {
        try twoThemes()
        let slot = try XCTUnwrap(slots.first, file: file, line: line)
        let clock = self.clock!
        let moved = FlagBox(false)
        hook.action = { _ in
            guard !moved.value else { return }
            moved.value = true
            clock.now = slot.addingTimeInterval(late)
        }
        await scheduler().appBecameActive()
        XCTAssertTrue(moved.value, "the compose ran into the slot", file: file, line: line)
        let night = try XCTUnwrap(log.runs().first?.repeatNights?.first, file: file, line: line)
        XCTAssertEqual(night.outcome, .notScheduled, file: file, line: line)
        XCTAssertFalse(ledger.load().contains(where: \.isRepeat), "no repeat row", file: file, line: line)
        XCTAssertFalse(notifier.scheduled.contains { $0.mode == RepeatComposeMeta.mode }, file: file, line: line)
        XCTAssertTrue(themeTries.load().isEmpty, "the theme does not rest", file: file, line: line)
    }

    func testComposeDoneAfterItsSlotSchedulesNothing() async throws {
        try await composeDone(120)
    }

    func testComposeDoneUnderAMinuteBeforeItsSlotSchedulesNothing() async throws {
        try await composeDone(-30)
    }

    // MARK: - The clock set back

    /// A backoff stamped later than now (the clock was set back after it)
    /// holds nothing back, and is gone.
    func testBackoffLaterThanNowHoldsNothingBack() async throws {
        try twoThemes()
        try state.update { $0.repeatUnavailableAt = self.start.addingTimeInterval(2 * 86_400) }
        await scheduler().appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First", "Second"])
        XCTAssertEqual(row(on: slots[0])?.themeId, "first")
        XCTAssertNil(state.load().repeatUnavailableAt)
    }

    /// A failed try stamped later than now rests the theme `tryCooldownDays` from now at most.
    func testFailedTryLaterThanNowRestsAWeekAtMost() async throws {
        try twoThemes()
        try themeTries.record("first", at: start.addingTimeInterval(30 * 86_400))
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["Second"], "First rests this week")
        XCTAssertEqual(themeTries.load()["first"], afterLifeWalk, "stored again at now")

        clock.advance(Double(RepeatTuning.standard.tryCooldownDays) * 86_400)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name).dropFirst().first, "First", "a week on")
    }

    // MARK: - Stored state

    /// F3: clear-all forgets the failed tries and the backoff; the tuning stays.
    func testClearAllForgetsTriesAndBackoffButKeepsTuning() async throws {
        try themeTries.record("first", at: start)
        try state.update { $0.repeatUnavailableAt = self.start }
        var tuning = RepeatTuning.standard
        tuning.rotationN = 5
        try repeatTuning.save(tuning)
        await scheduler().clearAll()
        XCTAssertTrue(themeTries.load().isEmpty)
        XCTAssertNil(state.load().repeatUnavailableAt)
        XCTAssertEqual(repeatTuning.load(), tuning)
    }

    func testStateSavedBeforeTheBackoffLoads() throws {
        let old = #"{"lastRunLeftDaysUnfilled":false,"outstanding":{},"lastFullRunAt":"2026-11-01T10:00:00Z"}"#
        let decoded = try TriggerMemory.decoder.decode(SchedulerState.self, from: Data(old.utf8))
        XCTAssertNil(decoded.repeatUnavailableAt)
        XCTAssertNotNil(decoded.lastFullRunAt)
        var state = decoded
        state.repeatUnavailableAt = start
        let back = try TriggerMemory.decoder.decode(SchedulerState.self, from: TriggerMemory.encoder.encode(state))
        XCTAssertEqual(back, state)
    }

    func testRepeatNightOutcomeDecodesLeniently() throws {
        let night = ScheduleRun.RepeatNight(slotDay: "2026-11-29", outcome: .notScheduled, themeName: "First")
        let back = try TriggerMemory.decoder.decode(ScheduleRun.RepeatNight.self,
                                                    from: TriggerMemory.encoder.encode(night))
        XCTAssertEqual(back, night)
        let newer = #"{"slotDay":"2026-11-29","outcome":"somethingNewer","tries":[],"calls":0}"#
        let read = try TriggerMemory.decoder.decode(ScheduleRun.RepeatNight.self, from: Data(newer.utf8))
        XCTAssertEqual(read.outcome, .owed, "an outcome of a newer build reads as a life night")
    }
}
