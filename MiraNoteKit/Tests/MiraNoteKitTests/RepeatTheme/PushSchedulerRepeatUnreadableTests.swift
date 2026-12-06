import XCTest
@testable import MiraNoteKit

/// A theme whose photos stay unreadable (still in iCloud; user decision
/// 11-30): its first unreadable endings in a row hold repeat turns back
/// like an outage (R14 b); the third rests it like its own failure.
final class PushSchedulerRepeatUnreadableTests: PushSchedulerTroubleCase {
    // MARK: - Three in a row rest the theme

    func testRoundTwoUnreadableThreeTimesRestsTheTheme() async throws {
        roundUnreadable.ids = Set(try twoThemes())
        let scheduler = reading()
        try await troubledRun(scheduler, 1, reason: Self.roundTwoUnreadable)
        try await troubledRun(scheduler, 2, reason: Self.roundTwoUnreadable)
        let held = state.load().repeatUnavailableAt

        await scheduler.appBecameActive()
        try assertRested(since: held, reason: Self.roundTwoUnreadable)
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty, "no photo read: no call sent")
        XCTAssertEqual(lastNight?.calls, 1)

        // An hour on, inside the old backoff had one been set: the next candidate.
        clock.advance(PushScheduler.fullRunInterval)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["Second"])
        XCTAssertEqual(row(on: slots[0])?.themeId, "second")
    }

    func testComposeUnreadableThreeTimesRestsTheTheme() async throws {
        let first = try twoThemes()
        library.unreadable = Set(first)
        let scheduler = reading()
        let reason = "First: \(ComposeSession.unreadableMessage)"
        try await troubledRun(scheduler, 1, reason: reason)
        try await troubledRun(scheduler, 2, reason: reason)
        let held = state.load().repeatUnavailableAt

        await scheduler.appBecameActive()
        try assertRested(since: held, reason: reason)
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First", "First", "First"],
                       "round 2 passed each time")

        clock.advance(PushScheduler.fullRunInterval)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name).last, "Second")
        XCTAssertEqual(row(on: slots[0])?.themeId, "second")
    }

    /// Only 3 of First's 12 days can be read for round 2: no call is paid
    /// for photos that cannot pass, and the turn counts as unreadable.
    func testRoundTwoReadOnUnderFiveDaysThreeTimesRestsTheTheme() async throws {
        let first = try twoThemes()
        roundUnreadable.ids = Set(first.dropFirst(3))
        let scheduler = reading()
        let reason = "First: photos of only 3 days could be read for round 2"
        try await troubledRun(scheduler, 1, reason: reason)
        try await troubledRun(scheduler, 2, reason: reason)
        let held = state.load().repeatUnavailableAt

        await scheduler.appBecameActive()
        try assertRested(since: held, reason: reason)
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty, "never a call on under 5 days")
    }

    // MARK: - What restarts the count, and what does not

    func testScheduledPushRestartsTheCount() async throws {
        let first = try twoThemes()
        roundUnreadable.ids = Set(first)
        let scheduler = reading()
        try await troubledRun(scheduler, 1, reason: Self.roundTwoUnreadable)
        try await troubledRun(scheduler, 2, reason: Self.roundTwoUnreadable)

        roundUnreadable.ids = []
        await scheduler.appBecameActive()
        let pushed = try XCTUnwrap(row(on: slots[0]))
        XCTAssertEqual(pushed.themeId, "first")
        XCTAssertNil(state.load().repeatTroubles, "a scheduled push starts the count over")

        // The push is taken back (as if its photos had gone): First may be tried again tonight.
        try ledger.save(ledger.load().map {
            guard $0.pushId == pushed.pushId else { return $0 }
            var row = $0
            row.removedAt = clock.now
            row.removedReason = .missing
            return row
        })
        roundUnreadable.ids = Set(first)
        clock.advance(PushScheduler.fullRunInterval)
        await scheduler.appBecameActive()
        XCTAssertEqual(lastNight?.outcome, .unavailable)
        XCTAssertTrue(themeTries.load().isEmpty, "the first of a new count: First does not rest")
        XCTAssertEqual(state.load().repeatTroubles, ["first": 1])
    }

    func testOutageKeepsTheCount() async throws {
        let first = try twoThemes()
        roundUnreadable.ids = Set(first)
        let scheduler = reading()
        try await troubledRun(scheduler, 1, reason: Self.roundTwoUnreadable)
        try await troubledRun(scheduler, 2, reason: Self.roundTwoUnreadable)

        roundUnreadable.ids = []
        rounds.roundTwoErrors = [ThemeRoundError.server(503)]
        await scheduler.appBecameActive()
        XCTAssertEqual(lastNight?.outcome, .unavailable)
        XCTAssertTrue(themeTries.load().isEmpty)
        XCTAssertEqual(state.load().repeatTroubles, ["first": 2], "an outage says nothing of the photos")

        clock.advance(PushScheduler.repeatBackoff)
        roundUnreadable.ids = Set(first)
        await scheduler.appBecameActive()
        XCTAssertEqual(Set(themeTries.load().keys), ["first"], "the third unreadable ending in a row")
        XCTAssertNil(state.load().repeatTroubles)
        XCTAssertEqual(lastNight?.outcome, .owed)
    }

    /// A rest for another reason (here round 2 finds First like a listed
    /// name) starts the count over.
    func testJudgmentRestartsTheCount() async throws {
        let first = try twoThemes()
        roundUnreadable.ids = Set(first)
        let scheduler = reading()
        try await troubledRun(scheduler, 1, reason: Self.roundTwoUnreadable)

        roundUnreadable.ids = []
        similar(for: ["First"])
        await scheduler.appBecameActive()
        XCTAssertEqual(Set(themeTries.load().keys), ["first"])
        XCTAssertNil(state.load().repeatTroubles)
    }

    // MARK: - A read that never answers

    /// Round 2's reads never answer (PhotoKit stuck on an iCloud photo):
    /// the run still ends, plans its life nights, and the turn ends
    /// unreadable with no call sent.
    private func neverAnswering(_ reads: (timeout: TimeInterval, budget: TimeInterval),
                                file: StaticString = #filePath, line: UInt = #line) async throws {
        try twoThemes()
        let scheduler = makeScheduler(themeEngine: engine(imageData: { _ in
            try? await Task.sleep(for: .seconds(3600))
            return nil
        }, reads: reads))
        let finished = await TimeLimit.first(within: 10) { () -> Bool? in
            await scheduler.appBecameActive()
            return true
        }
        XCTAssertEqual(finished, true, "the run ends", file: file, line: line)
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty, "no photo read, no call", file: file, line: line)
        XCTAssertEqual(nightModes, Array(repeating: false, count: 7), "life nights planned", file: file, line: line)
        XCTAssertEqual(state.load().repeatTroubles, ["first": 1], file: file, line: line)
        XCTAssertNotNil(state.load().repeatUnavailableAt, file: file, line: line)
        XCTAssertEqual(lastNight?.outcome, .unavailable, file: file, line: line)
        XCTAssertEqual(lastNight?.tries.last, Self.roundTwoUnreadable, file: file, line: line)
    }

    /// Each read gives up after its own time limit.
    func testRoundTwoReadsThatNeverAnswerTimeOut() async throws {
        try await neverAnswering((timeout: 0.05, budget: 30))
    }

    /// All the reads give up once the call's read budget is spent.
    func testRoundTwoReadsStopWhenTheReadBudgetIsSpent() async throws {
        try await neverAnswering((timeout: 30, budget: 0.2))
    }

    /// The read budget runs out after First's 6 oldest days are read: the
    /// call goes, and the answer leaving under 5 days is an unreadable
    /// ending (counted), not a judgment that rests First at once.
    func testShortAnswerOnReadsCutByTheBudgetIsUnreadable() async throws {
        try twoThemes()
        let quick = Set((16...21).map { "f-\($0)" })
        let scheduler = makeScheduler(themeEngine: engine(imageData: { id in
            if quick.contains(id) { return PushSchedulerThemeCase.bigJPEG }
            try? await Task.sleep(for: .seconds(3600))
            return nil
        }, reads: (timeout: 30, budget: 0.3)))
        rounds.roundTwoReply = { request, _ in FakeRoundClient.roundTwoAnswer(request, notBelonging: [1, 2]) }
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.first?.photos.count, 6, "the 6 days read before the budget ran out")
        XCTAssertTrue(themeTries.load().isEmpty, "First does not rest")
        XCTAssertEqual(state.load().repeatTroubles, ["first": 1])
        XCTAssertNotNil(state.load().repeatUnavailableAt)
        XCTAssertEqual(lastNight?.outcome, .unavailable)
        XCTAssertEqual(lastNight?.tries.last, "First: 4 days left after round 2 on the photos read in time")
    }

    // MARK: - Stored state

    /// A count saved before errors joined it (as `repeatUnreadable`) still loads.
    func testCountSavedUnderItsFirstNameLoads() throws {
        let old = #"{"lastRunLeftDaysUnfilled":false,"outstanding":{},"repeatUnreadable":{"first":2}}"#
        let decoded = try TriggerMemory.decoder.decode(SchedulerState.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.repeatTroubles, ["first": 2])
    }

    func testStateSavedBeforeTheCountLoads() throws {
        let old = #"{"lastRunLeftDaysUnfilled":false,"outstanding":{},"repeatUnavailableAt":"2026-11-01T10:00:00Z"}"#
        let decoded = try TriggerMemory.decoder.decode(SchedulerState.self, from: Data(old.utf8))
        XCTAssertNil(decoded.repeatTroubles)
        XCTAssertNotNil(decoded.repeatUnavailableAt)
        var state = decoded
        state.repeatTroubles = ["first": 2]
        let back = try TriggerMemory.decoder.decode(SchedulerState.self, from: TriggerMemory.encoder.encode(state))
        XCTAssertEqual(back, state)
    }

    func testClearAllForgetsTheCounts() async throws {
        try state.update { $0.repeatTroubles = ["first": 2] }
        await scheduler().clearAll()
        XCTAssertNil(state.load().repeatTroubles)
    }
}
