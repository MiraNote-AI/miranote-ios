import XCTest
@testable import MiraNoteKit

/// The story's "..." menu on repeat pushes (spec K1; rulings R5, R11): a
/// blocked theme's scheduled pushes are taken back, a life "not this day"
/// reaches a repeat push only through a shared photo, and the photos of a
/// blocked push are never shown by a repeat push.
final class PushSchedulerRepeatMenuTests: PushSchedulerThemeCase {
    private func lifeRow(on slot: Date) throws -> LedgerEntry {
        try XCTUnwrap(active.first { !$0.isRepeat && zone.calendar.isDate($0.scheduledFor, inSameDayAs: slot) })
    }

    /// Tonight a repeat push of "big", the nights after it life pushes.
    private func scheduleTonight() async throws -> PushScheduler {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, [true, false, false, false, false, false, false])
        return scheduler
    }

    func testNotThisThemeTakesBackItsScheduledPushesAndReplans() async throws {
        let scheduler = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)
        let ids = pushed.photoIds
        // The theme was renamed since; a small theme of it and another theme's push are scheduled too.
        try themeLibrary.save([big(name: "Renamed", members: ids), small("kid", name: "Soup", members: ids),
                               big("other", name: "Other", members: [])])
        var kid = oldRepeat("kid-push", at: slots[2])
        kid.themeId = "kid"
        var other = oldRepeat("other-push", at: slots[3])
        other.themeId = "other"
        try ledger.save(ledger.load() + [kid, other])

        // The ledger as the replan's first step (reconcile) finds it: the
        // takeback is the menu's own, not the replan's (dropBrokenRepeats).
        let ledger = self.ledger
        let seen = LedgerBox()
        notifier.onPendingOnce = { seen.rows = ledger.load() }
        let blocking = await scheduler.notThisTheme(pushed.pushId)
        await blocking?.value
        let beforeReplan = try XCTUnwrap(seen.rows, "the replan ran")
        for pushId in [pushed.pushId, "kid-push"] {
            XCTAssertEqual(beforeReplan.first { $0.pushId == pushId }?.removedReason, .menuTheme,
                           "\(pushId) taken back before the replan")
        }

        XCTAssertEqual(themeLibrary.load().first { $0.id == "big" }?.status, .blocked)
        let rows = ledger.load()
        for pushId in [pushed.pushId, "kid-push"] {
            let row = try XCTUnwrap(rows.first { $0.pushId == pushId })
            XCTAssertEqual(row.removedReason, .menuTheme, pushId)
            XCTAssertNotNil(row.removedAt)
            XCTAssertTrue(notifier.removedPending.contains(row.identifier), pushId)
        }
        XCTAssertEqual(rows.first { $0.pushId == pushed.pushId }?.menuAction, .notThisTheme)
        XCTAssertNil(rows.first { $0.pushId == "other-push" }?.removedReason, "another theme's push stays")
        // The replan filled tonight again, with a life push: the blocked theme is not a candidate.
        XCTAssertNotNil(try? lifeRow(on: slots[0]))
        XCTAssertFalse(active.contains { $0.themeId == "big" || $0.themeId == "kid" })
    }

    /// Decision 8, as for "Not this day": an install whose gate is closed (or
    /// not resolved yet) blocks the theme and takes back its pushes, but
    /// never reruns, so no photo leaves the phone.
    func testNotThisThemeWithoutReplanBlocksAndTakesBackButDoesNotRun() async throws {
        let scheduler = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)
        let runs = log.runs().count
        let submitted = client.submitted.count
        let roundTwos = rounds.roundTwoRequests.count
        let scheduled = notifier.scheduled.count

        await scheduler.menu(.notThisTheme, pushId: pushed.pushId, replan: false)

        XCTAssertEqual(themeLibrary.load().first { $0.id == "big" }?.status, .blocked)
        let row = try XCTUnwrap(ledger.load().first { $0.pushId == pushed.pushId })
        XCTAssertEqual(row.removedReason, .menuTheme)
        XCTAssertEqual(row.menuAction, .notThisTheme)
        XCTAssertTrue(notifier.removedPending.contains(row.identifier))
        XCTAssertEqual(log.runs().count, runs, "no run")
        XCTAssertEqual(client.submitted.count, submitted, "nothing sent to the compose")
        XCTAssertEqual(rounds.roundTwoRequests.count, roundTwos, "no round 2")
        XCTAssertEqual(notifier.scheduled.count, scheduled, "nothing scheduled")
        XCTAssertFalse(active.contains { zone.calendar.isDate($0.scheduledFor, inSameDayAs: slots[0]) },
                       "tonight stays empty until a run may plan it")
    }

    /// The story's own call takes the same `replan`.
    func testNotThisThemeCallWithoutReplanDoesNotRun() async throws {
        let scheduler = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)
        let runs = log.runs().count

        let blocking = await scheduler.notThisTheme(pushed.pushId, replan: false)
        XCTAssertNotNil(blocking, "there is a theme to block")
        await blocking?.value

        XCTAssertEqual(themeLibrary.load().first { $0.id == "big" }?.status, .blocked)
        XCTAssertEqual(ledger.load().first { $0.pushId == pushed.pushId }?.removedReason, .menuTheme)
        XCTAssertEqual(log.runs().count, runs, "no run")
    }

    /// Blocking a theme on the debug Themes page takes its pushes back at once, as "Not this theme" does.
    func testDebugBlockTakesBackTheThemesScheduledPushes() async throws {
        let scheduler = try await scheduleTonight()
        let pushed = try XCTUnwrap(activeRepeat.first)
        let ids = pushed.photoIds
        try themeLibrary.save([big(members: ids), small("kid", name: "Soup", members: ids),
                               big("other", name: "Other", members: [])])
        var kid = oldRepeat("kid-push", at: slots[2])
        kid.themeId = "kid"
        var other = oldRepeat("other-push", at: slots[3])
        other.themeId = "other"
        try ledger.save(ledger.load() + [kid, other])

        let replan = await scheduler.blockTheme("big")
        let taken = ledger.load()
        for pushId in [pushed.pushId, "kid-push"] {
            XCTAssertEqual(taken.first { $0.pushId == pushId }?.removedReason, .menuTheme,
                           "\(pushId) taken back at once")
        }
        await replan?.value
        XCTAssertNotNil(replan, "a push was taken back: the nights are planned again")

        XCTAssertEqual(themeLibrary.load().first { $0.id == "big" }?.status, .blocked)
        let rows = ledger.load()
        for pushId in [pushed.pushId, "kid-push"] {
            let row = try XCTUnwrap(rows.first { $0.pushId == pushId })
            XCTAssertEqual(row.removedReason, .menuTheme, pushId)
            XCTAssertTrue(notifier.removedPending.contains(row.identifier), pushId)
        }
        XCTAssertNil(rows.first { $0.pushId == pushed.pushId }?.menuAction, "no menu choice was made")
        XCTAssertNil(rows.first { $0.pushId == "other-push" }?.removedReason, "another theme's push stays")
        XCTAssertNotNil(try? lifeRow(on: slots[0]), "the freed night is planned again")
        XCTAssertFalse(active.contains { $0.themeId == "big" || $0.themeId == "kid" })
    }

    /// Blocked on the debug page while a run composes its push: nothing
    /// is scheduled yet to take back, and the push the compose brings back
    /// is not written. Tonight goes to life.
    func testDebugBlockDuringItsComposeLeavesNoPush() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let scheduler = scheduler()
        let client = self.client!
        let blocked = FlagBox(false)
        hook.action = { _ in
            // The first sleep of tonight's compose (the life walk polls before it).
            guard !blocked.value, client.repeatMetas.count == 1 else { return }
            let replan = await scheduler.blockTheme("big")
            XCTAssertNil(replan, "nothing to take back yet")
            blocked.value = true
        }
        await scheduler.appBecameActive()
        XCTAssertTrue(blocked.value, "blocked mid-compose")
        XCTAssertEqual(themeLibrary.load().first?.status, .blocked)
        XCTAssertFalse(ledger.load().contains { $0.themeId == "big" }, "no row of the blocked theme")
        let pushes = notifier.scheduled.filter { $0.themeId == "big" }.map { PushIdentifier.make($0.pushId) }
        XCTAssertTrue(notifier.pendingIds.isDisjoint(with: pushes), "no notification of it left")
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7), "tonight goes to life")
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.notScheduled])
    }

    /// Every night empty (hidden photos): the fills try A, B and C on the
    /// first nights. B, blocked while its compose runs, is not written, and
    /// no later night asks round 2 or the compose about it again.
    func testDebugBlockDuringAFillComposeAsksForItOnce() async throws {
        var rows: [ThemeRow] = []
        for (index, prefix) in ["a", "b", "c"].enumerated() {
            let ids = try seed(prefix, days: Array((10 + index * 15)...(21 + index * 15)))
            rows.append(big(prefix, name: prefix.uppercased(), members: ids))
        }
        try themeLibrary.save(rows)
        library.assetsList = library.assetsList.map {
            LibraryAsset(id: $0.id, takenAt: $0.takenAt, location: $0.location, isFavorite: $0.isFavorite,
                         isEdited: $0.isEdited, isScreenshot: $0.isScreenshot, isHidden: true, isVideo: $0.isVideo,
                         originalFilename: $0.originalFilename, burstId: $0.burstId)
        }
        let scheduler = scheduler()
        let client = self.client!
        let blocked = FlagBox(false)
        hook.action = { _ in
            guard !blocked.value, client.repeatMetas.count == 2 else { return }
            blocked.value = true
            _ = await scheduler.blockTheme("b")
        }
        await scheduler.appBecameActive()
        XCTAssertTrue(blocked.value, "B blocked mid-compose")
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["A", "B", "C"])
        XCTAssertEqual(client.repeatMetas.count, 3, "one compose each")
        XCTAssertEqual(activeRepeat.map(\.themeId), ["a", "c"], "C takes the night after B's")
        let nights = log.runs().first?.repeatNights?.map { "\($0.themeName ?? "-") \($0.outcome)" }
        XCTAssertEqual(nights, ["A scheduled", "B notScheduled", "C scheduled"])
    }

    /// Blocked while the run composes tonight's push of another theme, a
    /// theme is not asked about for the run's next repeat turn.
    func testDebugBlockDuringARepeatComposeKeepsItFromTheNextTurn() async throws {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        try deliveredLife(3)
        let scheduler = scheduler()
        let client = self.client!
        let blocked = FlagBox(false)
        hook.action = { _ in
            guard !blocked.value, client.repeatMetas.count == 1 else { return }
            blocked.value = true
            _ = await scheduler.blockTheme("second")
        }
        await scheduler.appBecameActive()
        XCTAssertTrue(blocked.value, "Second blocked during First's compose")
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First"], "Second is not asked about")
        XCTAssertEqual(client.repeatMetas.count, 1)
        XCTAssertEqual(activeRepeat.map(\.themeId), ["first"])
    }

    func testNotThisDayKeepsRepeatPushWithoutSharedPhoto() async throws {
        let scheduler = try await scheduleTonight()
        let repeatRow = try XCTUnwrap(activeRepeat.first)
        let life = try lifeRow(on: slots[1])
        try ledger.update(repeatRow.pushId) { $0.belongsTo = life.belongsTo }
        XCTAssertTrue(Set(repeatRow.photoIds).isDisjoint(with: life.photoIds))

        await scheduler.menu(.notThisDay, pushId: life.pushId, replan: false)

        XCTAssertEqual(ledger.load().first { $0.pushId == life.pushId }?.removedReason, .menuDay)
        let kept = try XCTUnwrap(ledger.load().first { $0.pushId == repeatRow.pushId })
        XCTAssertNil(kept.removedReason, "its belongs-to day alone does not take a repeat push back")
        XCTAssertTrue(kept.isActive)

        // The next run's sweep (dropDisallowed) keeps it too.
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(activeRepeat.map(\.pushId), [repeatRow.pushId])
    }

    func testNotThisDayTakesBackRepeatPushSharingAPhoto() async throws {
        let scheduler = try await scheduleTonight()
        let repeatRow = try XCTUnwrap(activeRepeat.first)
        let life = try lifeRow(on: slots[1])
        let shared = try XCTUnwrap(repeatRow.photoIds.first)
        try ledger.update(life.pushId) { $0.photoIds.append(shared) }

        await scheduler.menu(.notThisDay, pushId: life.pushId, replan: false)

        XCTAssertEqual(ledger.load().first { $0.pushId == repeatRow.pushId }?.removedReason, .menuDay)
        XCTAssertTrue(notifier.removedPending.contains(repeatRow.identifier))
    }

    func testBlockedPhotoIsNotUsedByARepeatPush() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        // Six of the ten days are in a blocked push: four days are left, under the five a push needs.
        try preferences.update { $0.blockedPhotos["2020-01-01"] = Array(ids.prefix(6)) }
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertTrue(activeRepeat.isEmpty, "the night stays a life night")
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty)

        // Run again: still no repeat push with the blocked photos (no ping-pong).
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertTrue(activeRepeat.isEmpty)
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty)
    }
}

/// Ledger rows read from inside a hook.
private final class LedgerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [LedgerEntry]?
    var rows: [LedgerEntry]? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
