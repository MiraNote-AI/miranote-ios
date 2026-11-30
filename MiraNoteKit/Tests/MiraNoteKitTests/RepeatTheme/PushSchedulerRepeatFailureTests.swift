import XCTest
@testable import MiraNoteKit

/// When things go wrong (handoff 3b block 4): photos deleted after a push
/// was planned, the backend failing, limited photo access, notifications
/// off, a time-zone change, a relaunch.
final class PushSchedulerRepeatFailureTests: PushSchedulerThemeCase {
    /// Tonight a repeat push of "big" (ten days of photos), the nights after it life pushes.
    private func scheduleTonight() async throws -> PushScheduler {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, [true, false, false, false, false, false, false])
        return scheduler
    }

    private func deletePhotos(_ ids: some Sequence<String>) {
        let gone = Set(ids)
        library.assetsList.removeAll { gone.contains($0.id) }
    }

    private var libraryIds: Set<String> { Set(library.assetsList.map(\.id)) }

    // MARK: - Photos deleted after the push was planned (Review Focus 3)

    func testScheduledRepeatWithFewerThanFivePhotosIsTakenBack() async throws {
        let scheduler = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)
        XCTAssertEqual(pushed.photoIds.count, 7)
        let themes = themeLibrary.load()

        deletePhotos(pushed.photoIds.prefix(3))
        clock.advance(3600)
        await scheduler.appBecameActive()

        let taken = try XCTUnwrap(ledger.load().first { $0.pushId == pushed.pushId })
        XCTAssertEqual(taken.removedReason, .missing, "four photos left: taken back")
        XCTAssertTrue(notifier.removedPending.contains(pushed.identifier))
        let again = try XCTUnwrap(row(on: slots[0]), "the night is planned again in the same run")
        XCTAssertNotEqual(again.pushId, pushed.pushId)
        XCTAssertEqual(again.themeId, "big", "seven days are left: the theme is pushed again")
        XCTAssertTrue(Set(again.photoIds).isSubset(of: libraryIds), "only photos still in the library")
        XCTAssertEqual(rounds.roundTwoRequests.count, 2)
        XCTAssertEqual(themeLibrary.load(), themes, "the theme is untouched")
        XCTAssertEqual(active.count, 7)
    }

    func testScheduledRepeatWithFiveLeftStays() async throws {
        let scheduler = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)

        deletePhotos(pushed.photoIds.prefix(2))
        clock.advance(3600)
        await scheduler.appBecameActive()

        XCTAssertEqual(activeRepeat.map(\.pushId), [pushed.pushId], "five photos left: the push stays")
        XCTAssertFalse(notifier.removedPending.contains(pushed.identifier))
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "no round 2 for a night already held")
        XCTAssertEqual(log.runs().first?.repeatNights?.first?.outcome, .kept)
    }

    func testScheduledRepeatOfANowSensitiveThemeIsTakenBack() async throws {
        let scheduler = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)
        try themeLibrary.save([big(members: pushed.photoIds, status: .sensitive)])

        clock.advance(3600)
        await scheduler.appBecameActive()

        XCTAssertEqual(ledger.load().first { $0.pushId == pushed.pushId }?.removedReason, .menuTheme)
        XCTAssertTrue(notifier.removedPending.contains(pushed.identifier))
        XCTAssertTrue(activeRepeat.isEmpty)
        XCTAssertEqual(row(on: slots[0])?.isRepeat, false, "tonight is a life night again")
    }

    func testScheduledRepeatUnderABlockedBigThemeIsTakenBack() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids), small("kid", name: "Soup", members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let pushed = try XCTUnwrap(activeRepeat.first)
        XCTAssertEqual(pushed.themeId, "kid")
        try themeLibrary.save([big(members: ids, status: .blocked), small("kid", name: "Soup", members: ids)])

        clock.advance(3600)
        await scheduler.appBecameActive()

        XCTAssertEqual(ledger.load().first { $0.pushId == pushed.pushId }?.removedReason, .menuTheme)
        XCTAssertTrue(activeRepeat.isEmpty)
        XCTAssertEqual(themeLibrary.load().first { $0.id == "kid" }?.status, .active, "its own status is unchanged")
    }

    /// The held rows' photos are looked up by id, and only when a repeat push is held.
    func testHeldRowsPhotosAreLookedUpByIdOnlyWhenHeld() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let held = try XCTUnwrap(activeRepeat.first)
        XCTAssertTrue(library.existingLookups.isEmpty, "no repeat push held before the run: no lookup")

        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(library.existingLookups, [held.photoIds.sorted()], "exactly the held photos, once")
    }

    // MARK: - The backend fails (I4)

    func testTimeoutAndBadAnswerFallBackToLife() async throws {
        let ids = try seed("t", days: Array(10...19))
        for failure in ["timeout", "not JSON"] {
            try themeLibrary.save([big(members: ids)])
            try deliveredLife(3)
            if failure == "timeout" {
                // A gateway timeout; the model's own failure rests the theme (R14 a, PushSchedulerRepeatBackoffTests).
                rounds.roundTwoErrors = [ThemeRoundError.server(504)]
            } else {
                rounds.roundTwoReply = { _, _ in "the model said no JSON" }
            }
            await scheduler().appBecameActive()
            XCTAssertEqual(nightModes, Array(repeating: false, count: 7), failure)
            XCTAssertEqual(rounds.roundTwoRequests.count, 1, "\(failure): no more round-2 calls this run")
            XCTAssertTrue(client.repeatMetas.isEmpty, failure)
            XCTAssertTrue(themeTries.load().isEmpty, "\(failure): no theme cooled down")
            XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable], failure)
            XCTAssertEqual(log.runs().first?.scheduledDays.count, 7, failure)
            try freshStores()
        }
    }

    // MARK: - Limited photo access

    func testLimitedLibraryPushesOnlyReadablePhotosAndKeepsThemes() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let themes = themeLibrary.load()
        let records = themePhotos.loadAll()
        library.access = .limited
        // Limited access: PhotoKit lists only the allowed photos.
        deletePhotos(ids.prefix(3))
        let scheduler = scheduler()
        await scheduler.appBecameActive()

        let pushed = try XCTUnwrap(activeRepeat.first)
        XCTAssertEqual(pushed.scheduledFor, slots[0])
        XCTAssertTrue(Set(pushed.photoIds).isSubset(of: libraryIds), "only the allowed photos are pushed")
        let record = try XCTUnwrap(self.records.load(pushed.pushId))
        XCTAssertTrue(Set(record.photoIds.values).isSubset(of: libraryIds))
        XCTAssertEqual(themeLibrary.load(), themes, "the theme keeps every member")
        XCTAssertEqual(themePhotos.loadAll(), records)

        // Fewer allowed later: the push is taken back, the theme still kept whole.
        deletePhotos(pushed.photoIds.prefix(3))
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(ledger.load().first { $0.pushId == pushed.pushId }?.removedReason, .missing)
        XCTAssertTrue(activeRepeat.isEmpty, "four readable days: no repeat push")
        XCTAssertEqual(themeLibrary.load(), themes)
        XCTAssertEqual(themePhotos.loadAll(), records)
    }

    // MARK: - Notifications off

    func testNotificationsOffSchedulesNoRepeatAndLogsOnlyTheLifeRefusal() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        notifier.allowed = false
        await scheduler().appBecameActive()
        XCTAssertTrue(activeRepeat.isEmpty)
        XCTAssertTrue(notifier.scheduled.isEmpty)
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty, "no round 2 for nights that cannot be pushed")
        XCTAssertTrue(client.repeatMetas.isEmpty)
        XCTAssertTrue(themeTries.load().isEmpty, "no theme rests")
        let run = try XCTUnwrap(log.runs().first)
        XCTAssertNil(run.repeatNights, "no repeat turn ran, so none failed")
        XCTAssertEqual(run.error, "notificationsOff", "the life plan's refusal, as before")
        XCTAssertTrue(state.load().lastRunLeftDaysUnfilled)
    }

    func testNotificationsOffSchedulesNoRepeatAndTurnedOnPlansAgain() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        notifier.allowed = false
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertTrue(activeRepeat.isEmpty)

        notifier.allowed = true
        clock.advance(10 * 60)
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, [true, false, false, false, false, false, false], "within the hour, it plans")
        XCTAssertEqual(rounds.roundTwoRequests.count, 1)
    }

    // MARK: - Time zone or date changed

    func testTimeZoneChangeKeepsRotationAndOnePushANight() async throws {
        let scheduler = try await scheduleTonight()
        let rotation = RepeatRotation(ledger: ledger.load(), n: RepeatTuning.standard.rotationN).lifeSinceRepeat
        let before = active

        // Chicago (UTC-5) to Dubai (UTC+4): +9 h, and the local date is the next day.
        zone.zone = TimeZone(identifier: "Asia/Dubai")!
        clock.advance(6 * 3600)
        XCTAssertNotEqual(slotDay(clock.now), SchedulePlanner.day(clock.now, calendar: {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Chicago")!
            return calendar
        }()))
        await scheduler.appBecameActive()

        XCTAssertEqual(log.runs().first?.trigger, "timeZone")
        for row in before {
            XCTAssertEqual(ledger.load().first { $0.pushId == row.pushId }?.removedReason, .timeZone)
        }
        XCTAssertEqual(RepeatRotation(ledger: ledger.load(), n: RepeatTuning.standard.rotationN).lifeSinceRepeat,
                       rotation, "the rotation count is the same")
        let days = active.map { slotDay($0.scheduledFor) }
        XCTAssertEqual(days.count, Set(days).count, "at most one push a local night")
        XCTAssertEqual(active.count, 7)
        XCTAssertEqual(activeRepeat.count, 1, "one repeat push in the seven nights, as before")
    }

    // MARK: - Relaunch

    func testRelaunchKeepsScheduledRepeatAndContinues() async throws {
        _ = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)

        // The app was killed: a new scheduler over the same stores and notification center.
        clock.advance(3600)
        await scheduler().appBecameActive()
        XCTAssertEqual(activeRepeat, [pushed], "the scheduled push is still there")
        XCTAssertTrue(notifier.pendingIds.contains(pushed.identifier))
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "no round-2 call for the night it holds")
        XCTAssertEqual(client.repeatMetas.count, 1)
        XCTAssertEqual(active.count, 7, "the other nights are planned on")
        XCTAssertEqual(log.runs().first?.repeatNights?.first?.outcome, .kept)
    }
}

/// The repeat pass cut short: iOS ends the background time, or the tester
/// clears everything or turns the trigger off while a repeat push is made.
final class PushSchedulerRepeatInterruptTests: PushSchedulerThemeCase {
    /// Every pending push of ours has an active row, and every active row is pending.
    private func assertPendingMatchesLedger(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let pending = notifier.pendingIds.filter(PushIdentifier.isOurs)
        XCTAssertEqual(pending, Set(active.map(\.identifier)), message, file: file, line: line)
    }

    /// Life nights only, then a theme: the replan's turn composes (night 4).
    private func lifeThenTheme() async throws -> PushScheduler {
        let ids = try seed("t", days: Array(10...19))
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertFalse(state.load().lastRunLeftDaysUnfilled)
        try themeLibrary.save([big(members: ids)])
        return scheduler
    }

    // MARK: - C1: background time ends during the repeat pass

    func testBackgroundExpiryDuringRepeatComposeLeavesNightsUnfilled() async throws {
        let scheduler = try await lifeThenTheme()
        let fired = FlagBox(false)
        let saved = StateBox()
        let state = self.state
        library.beforeUpload = {
            guard !fired.value else { return }
            fired.value = true
            await scheduler.backgroundTimeExpired()
            // What is on disk if iOS ends the app now.
            saved.value = state.load()
        }
        clock.advance(10 * 60)
        await scheduler.replan()
        XCTAssertTrue(fired.value, "the repeat compose read its photos")
        let killed = try XCTUnwrap(saved.value)
        XCTAssertTrue(killed.lastRunLeftDaysUnfilled, "ended mid-compose: the nights count as unfilled")

        // The app was ended there: the next return, within the hour, still runs.
        try self.state.save(killed)
        let runs = log.runs().count
        clock.advance(10 * 60)
        await self.scheduler().appBecameActive()
        XCTAssertEqual(log.runs().count, runs + 1, "the gate is open")
    }

    // MARK: - C2: cleared or turned off mid-pass

    private enum Cut { case clearAll, turnOff }

    private static func cut(_ how: Cut, _ scheduler: PushScheduler) async {
        switch how {
        case .clearAll: await scheduler.clearAll()
        case .turnOff: await scheduler.turnOff(.appStore)
        }
    }

    func testClearAllDuringRepeatComposeLeavesNoStrayPush() async throws {
        try await cutDuringCompose(.clearAll)
    }

    func testTurnOffDuringRepeatComposeLeavesNoStrayPush() async throws {
        try await cutDuringCompose(.turnOff)
    }

    func testClearAllDuringRepeatScheduleLeavesNoStrayPush() async throws {
        try await cutDuringSchedule(.clearAll)
    }

    func testTurnOffDuringRepeatScheduleLeavesNoStrayPush() async throws {
        try await cutDuringSchedule(.turnOff)
    }

    /// `how` while the repeat compose reads its photos.
    private func cutDuringCompose(_ how: Cut) async throws {
        let scheduler = try await lifeThenTheme()
        let fired = FlagBox(false)
        library.beforeUpload = {
            guard !fired.value else { return }
            fired.value = true
            await Self.cut(how, scheduler)
        }
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertTrue(fired.value)
        XCTAssertFalse(notifier.scheduled.contains { $0.mode == RepeatComposeMeta.mode }, "nothing was scheduled")
        XCTAssertTrue(activeRepeat.isEmpty)
        XCTAssertTrue(records.all().allSatisfy { $0.mode == nil }, "no repeat record is left")
        assertPendingMatchesLedger("after \(how)")
    }

    /// `how` while the repeat push's notification is being added.
    private func cutDuringSchedule(_ how: Cut) async throws {
        let scheduler = try await lifeThenTheme()
        let fired = FlagBox(false)
        let notifier = self.notifier!
        notifier.onSchedule = {
            guard !fired.value, notifier.scheduled.last?.mode == RepeatComposeMeta.mode else { return }
            fired.value = true
            await Self.cut(how, scheduler)
        }
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertTrue(fired.value)
        let identifier = try XCTUnwrap(zip(notifier.scheduled, notifier.scheduledIdentifiers)
            .first { $0.0.mode == RepeatComposeMeta.mode }?.1)
        XCTAssertFalse(notifier.pendingIds.contains(identifier), "the repeat request is taken back")
        XCTAssertFalse(ledger.load().contains { $0.identifier == identifier }, "no row for it")
        XCTAssertTrue(activeRepeat.isEmpty)
        XCTAssertTrue(records.all().allSatisfy { $0.mode == nil }, "no repeat record is left")
        assertPendingMatchesLedger("after \(how)")
    }
}

/// A state read from inside a hook.
private final class StateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SchedulerState?
    var value: SchedulerState? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
