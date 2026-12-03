import XCTest
@testable import MiraNoteKit

/// The order of a run (I3, M1): the life plan and every life compose
/// first, then one walk over the nights for the repeat turns and fills.
final class PushSchedulerRepeatOrderTests: PushSchedulerThemeCase {
    /// What `take` saw at the run's first round-2 call (round 2 passes every
    /// theme, but those named in `similar`).
    private func atFirstRoundTwo<Value>(similar names: Set<String> = [],
                                        _ take: @escaping @Sendable () -> Value) -> FirstSeen<Value> {
        let seen = FirstSeen<Value>()
        rounds.roundTwoReply = { request, _ in
            seen.keep(take)
            return FakeRoundClient.roundTwoAnswer(request, similar: names.contains(request.theme.name) ? ["Scale"] : [])
        }
        return seen
    }

    /// Hidden photos never form a life fragment; the theme code still reads them.
    private func hideAll() {
        library.assetsList = library.assetsList.map {
            LibraryAsset(id: $0.id, takenAt: $0.takenAt, location: $0.location, isFavorite: $0.isFavorite,
                         isEdited: $0.isEdited, isScreenshot: $0.isScreenshot, isHidden: true, isVideo: $0.isVideo,
                         originalFilename: $0.originalFilename, burstId: $0.burstId)
        }
    }

    /// Three themes on photos no life fragment forms from, and no life group yet.
    private func threeHiddenThemes() throws {
        library.assetsList = []
        let first = try seed("a", days: Array(10...21))
        let second = try seed("b", days: Array(30...41))
        let third = try seed("c", days: Array(50...61))
        try themeLibrary.save([big("a", name: "A", members: first), big("b", name: "B", members: second),
                               big("c", name: "C", members: third)])
        hideAll()
    }

    /// "R" for a repeat push, "L" for a life push, "-" for none, night by night.
    private var modes: [String] {
        slots.map { slot in row(on: slot).map { $0.isRepeat ? "R" : "L" } ?? "-" }
    }

    private var lifeSubmits: [String] {
        client.events.filter { $0.hasPrefix("submit") && $0 != "submit \(FakeClient.repeatDate)" }
    }

    // MARK: - G1: life composes first

    func testEveryLifeComposeIsSubmittedBeforeTheFirstRoundTwoCall() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let client = self.client!
        let seen = atFirstRoundTwo { client.events.filter { $0.hasPrefix("submit") } }
        await scheduler().appBecameActive()
        XCTAssertEqual(nightModes, [true, false, false, false, false, false, false], "tonight is the turn")
        XCTAssertEqual(lifeSubmits.count, 7, "each night's fragment, the turn night's too (its answer is cached)")
        XCTAssertEqual(try XCTUnwrap(seen.value, "round 2 was asked"), lifeSubmits,
                       "every life compose went out before round 2, and no repeat compose")
        XCTAssertEqual(client.events.last { $0.hasPrefix("submit") }, "submit \(FakeClient.repeatDate)")
    }

    // MARK: - G2: a failed turn keeps its night's life push

    func testTurnWithNoPassingThemeKeepsTheLifePushItsNightAlreadyHad() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let ledger = self.ledger
        let seen = atFirstRoundTwo(similar: ["Dinner"]) { ledger.load().filter(\.isActive) }
        await scheduler().appBecameActive()
        let before = try XCTUnwrap(seen.value, "round 2 was asked")
        let tonight = try XCTUnwrap(before.first { zone.calendar.isDate($0.scheduledFor, inSameDayAs: slots[0]) },
                                    "tonight's life push was scheduled before its turn")
        XCTAssertEqual(row(on: slots[0])?.pushId, tonight.pushId, "the turn found nothing: the push stays")
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.owed])
        XCTAssertEqual(log.runs().first?.emptyDays, [:])
    }

    func testTurnWhoseComposeIsUnavailableKeepsTheLifePushItsNightAlreadyHad() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        client.repeatSubmitErrors = [ComposeError.unauthorized]
        let ledger = self.ledger
        let seen = atFirstRoundTwo { ledger.load().filter(\.isActive) }
        await scheduler().appBecameActive()
        let before = try XCTUnwrap(seen.value, "round 2 was asked")
        let tonight = try XCTUnwrap(before.first { zone.calendar.isDate($0.scheduledFor, inSameDayAs: slots[0]) },
                                    "tonight's life push was scheduled before its turn")
        XCTAssertEqual(row(on: slots[0])?.pushId, tonight.pushId, "the compose was unavailable: the push stays")
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7))
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable])
        XCTAssertTrue(themeTries.load().isEmpty)
    }

    // MARK: - G3: no two repeat nights in a row while a life fragment was free (M1)

    /// The adversarial review's proof (M1): tonight has no life fragment
    /// (the only one is too recent for tonight), tomorrow does. Tonight is
    /// filled, which restarts the count: tomorrow is not a turn.
    func testEmptyNightBeforeTheTurnIsFilledAndTheNextNightStaysLife() async throws {
        try threeHiddenThemes()
        library.add("m", start: start.addingTimeInterval(-2 * 3600), count: 6)
        try deliveredLife(2)
        await scheduler().appBecameActive()
        XCTAssertEqual(Array(modes.prefix(2)), ["R", "L"], "\(modes)")
        XCTAssertEqual(row(on: slots[1])?.belongsTo, day("m"), "tomorrow keeps the life fragment")
    }

    /// A turn due tonight while tomorrow already holds a repeat push: the
    /// held push counts as the turn, tonight stays life.
    func testTurnBeforeANightHoldingARepeatPushStaysLife() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        try ledger.save(ledger.load() + [oldRepeat("R1", at: slots[1])])
        // Written under today's copy rules: the launch does not take R1 back.
        try state.update { $0.copyVersion = TriggerMemory.copyVersion }
        await scheduler().appBecameActive()
        XCTAssertEqual(modes, ["L", "R", "L", "L", "L", "R", "L"], "tonight stays life; R1 resets the count")
        XCTAssertEqual(row(on: slots[1])?.pushId, "R1")
        let nights = try XCTUnwrap(log.runs().first?.repeatNights)
        XCTAssertEqual(nights.first, ScheduleRun.RepeatNight(slotDay: slotDay(slots[0]), outcome: .owed,
                                                             tries: [PushScheduler.turnLeftToNextNight]))
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "only night 6's turn asked round 2")
    }

    /// The debug page walks the rotation as the run does: the turn due
    /// tonight is left to tomorrow's repeat push.
    func testPlanPageShowsTheTurnLeftToTheNextNight() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        try ledger.save(ledger.load() + [oldRepeat("R1", at: slots[1])])
        try state.update { $0.copyVersion = TriggerMemory.copyVersion }
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        let snapshot = await scheduler.snapshot()
        let plan = try XCTUnwrap(snapshot.repeatPlan)
        XCTAssertEqual(plan.lifeSinceRepeat, 3)
        XCTAssertEqual(plan.nextTurnDay, slotDay(slots[1]), "tomorrow's repeat push takes the turn")
    }

    /// A turn due tonight, a life fragment for tonight only, and tomorrow
    /// empty: tomorrow's fill takes the turn, tonight keeps its fragment.
    func testTurnBeforeAnEmptyNightIsLeftToThatNightsFill() async throws {
        try threeHiddenThemes()
        library.add("m", start: start.addingTimeInterval(-3 * 86_400), count: 6)
        try deliveredLife(3)
        await scheduler().appBecameActive()
        XCTAssertEqual(Array(modes.prefix(2)), ["L", "R"], "\(modes)")
        XCTAssertEqual(row(on: slots[0])?.belongsTo, day("m"))
        XCTAssertEqual(log.runs().first?.repeatNights?.first?.tries, [PushScheduler.turnLeftToNextNight])
    }

    // MARK: - G5: no extra compose

    /// Nights already planned: the turn takes one night's push, and no life
    /// compose is paid that run. Next run the displaced fragment moves to a
    /// later night on its stored answer, again with no compose.
    func testDisplacedLifePushCostsNoCompose() async throws {
        let ids = try seed("t", days: Array(10...19))
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(lifeSubmits.count, 7)
        let fourth = try XCTUnwrap(row(on: slots[3]))

        try themeLibrary.save([big(members: ids)])
        clock.advance(3600)
        await scheduler.appBecameActive()
        XCTAssertEqual(nightModes, [false, false, false, true, false, false, false])
        XCTAssertEqual(ledger.load().first { $0.pushId == fourth.pushId }?.removedReason, .replaced)
        XCTAssertEqual(lifeSubmits.count, 7, "the turn's run composed no life fragment")

        clock.advance(3600)
        await scheduler.appBecameActive()
        let moved = try XCTUnwrap(active.first { $0.groupKey == fourth.groupKey }, "planned again")
        XCTAssertGreaterThan(moved.scheduledFor, slots[3])
        XCTAssertEqual(lifeSubmits.count, 7, "moved on its stored answer")
        XCTAssertEqual(client.repeatMetas.count, 1)
    }

    // MARK: - G6: a run killed during repeat work

    /// The app killed at the first round-2 call: what is on disk then (and
    /// pending in the notification center) is what the next launch finds.
    /// Every life night is scheduled already; that launch pays no life compose.
    func testRunKilledDuringRepeatWorkLeavesEveryLifeNightScheduled() async throws {
        let ids = try seed("t", days: Array(10...19))
        try themeLibrary.save([big(members: ids)])
        try deliveredLife(3)
        let folder = self.folder!
        let notifier = self.notifier!
        let disk = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: disk) }
        let seen = atFirstRoundTwo { () -> Set<String> in
            try? FileManager.default.copyItem(at: folder, to: disk)
            return notifier.pendingIds
        }
        await scheduler().appBecameActive()
        let pending = try XCTUnwrap(seen.value, "round 2 was asked")

        // The next launch, on what the killed run left.
        self.folder = disk
        self.notifier = FakeNotifier()
        self.notifier.pendingIds = pending
        client = FakeClient()
        rounds = FakeRoundClient()
        let left = active
        XCTAssertEqual(left.count, 7, "every life night was scheduled before round 2")
        XCTAssertTrue(left.allSatisfy { !$0.isRepeat && pending.contains($0.identifier) })
        XCTAssertEqual(state.load().outstanding, [:], "no life job left to pay again")
        await scheduler().appBecameActive()
        XCTAssertEqual(lifeSubmits, [], "the next launch composes no life fragment")
        XCTAssertEqual(nightModes, [true, false, false, false, false, false, false])
    }
}

/// The first value kept, from any thread.
private final class FirstSeen<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: Value?

    var value: Value? { lock.withLock { kept } }

    func keep(_ take: () -> Value) {
        lock.withLock {
            if kept == nil { kept = take() }
        }
    }
}
