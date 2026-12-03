import XCTest
@testable import MiraNoteKit

/// A theme whose photos stay unreadable (still in iCloud; user decision
/// 11-30): its first unreadable endings in a row hold repeat turns back
/// like an outage (R14 b); the third rests it like its own failure.
final class PushSchedulerRepeatUnreadableTests: PushSchedulerThemeCase {
    /// The photos round 2 cannot read.
    private let roundUnreadable = PhotoSwitch()

    /// First ranked above Second; three life pushes delivered: tonight is a
    /// repeat turn. Returns First's photos.
    @discardableResult
    private func twoThemes() throws -> [String] {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        try deliveredLife(3)
        return first
    }

    /// A scheduler whose round 2 cannot read `roundUnreadable`'s photos.
    private func reading() -> PushScheduler {
        let unreadable = roundUnreadable
        return makeScheduler(themeEngine: engine(imageData: { id in
            unreadable.contains(id) ? nil : PushSchedulerThemeCase.bigJPEG
        }))
    }

    private var lastNight: ScheduleRun.RepeatNight? { log.runs().first?.repeatNights?.first }

    private static let roundTwoUnreadable = "First: no photo could be read for round 2"
    private static let rested = "First: photos unreadable 3 times in a row"

    /// One run, then three hours on (past the backoff).
    private func unreadableRun(_ scheduler: PushScheduler, _ count: Int, reason: String,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let began = clock.now
        await scheduler.appBecameActive()
        XCTAssertTrue(themeTries.load().isEmpty, "unreadable \(count): no theme rests", file: file, line: line)
        // Set when the turn failed: the run's compose polls move the clock on a few seconds.
        let since = try XCTUnwrap(state.load().repeatUnavailableAt, "unreadable \(count): held back",
                                  file: file, line: line)
        XCTAssertTrue((began...clock.now).contains(since), file: file, line: line)
        XCTAssertEqual(state.load().repeatUnreadable, ["first": count], file: file, line: line)
        let night = try XCTUnwrap(lastNight, file: file, line: line)
        XCTAssertEqual(night.outcome, .unavailable, file: file, line: line)
        XCTAssertEqual(night.tries.last, reason, file: file, line: line)
        clock.advance(PushScheduler.repeatBackoff)
    }

    /// The third unreadable ending in a row: First rests at once, no
    /// backoff is set, its count is gone and the night is a life night.
    private func assertRested(since held: Date?, reason: String,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(Set(themeTries.load().keys), ["first"], "First rests", file: file, line: line)
        XCTAssertNil(state.load().repeatUnreadable, "its count starts over", file: file, line: line)
        XCTAssertEqual(state.load().repeatUnavailableAt, held, "no new backoff", file: file, line: line)
        let night = try XCTUnwrap(lastNight, file: file, line: line)
        XCTAssertEqual(night.outcome, .owed, file: file, line: line)
        XCTAssertEqual(Array(night.tries.suffix(2)), [reason, Self.rested], file: file, line: line)
        XCTAssertFalse(row(on: slots[0])?.isRepeat ?? true, "tonight falls back to life", file: file, line: line)
    }

    // MARK: - Three in a row rest the theme

    func testRoundTwoUnreadableThreeTimesRestsTheTheme() async throws {
        roundUnreadable.ids = Set(try twoThemes())
        let scheduler = reading()
        try await unreadableRun(scheduler, 1, reason: Self.roundTwoUnreadable)
        try await unreadableRun(scheduler, 2, reason: Self.roundTwoUnreadable)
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
        try await unreadableRun(scheduler, 1, reason: reason)
        try await unreadableRun(scheduler, 2, reason: reason)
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
        try await unreadableRun(scheduler, 1, reason: reason)
        try await unreadableRun(scheduler, 2, reason: reason)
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
        try await unreadableRun(scheduler, 1, reason: Self.roundTwoUnreadable)
        try await unreadableRun(scheduler, 2, reason: Self.roundTwoUnreadable)

        roundUnreadable.ids = []
        await scheduler.appBecameActive()
        let pushed = try XCTUnwrap(row(on: slots[0]))
        XCTAssertEqual(pushed.themeId, "first")
        XCTAssertNil(state.load().repeatUnreadable, "a scheduled push starts the count over")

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
        XCTAssertEqual(state.load().repeatUnreadable, ["first": 1])
    }

    func testOutageKeepsTheCount() async throws {
        let first = try twoThemes()
        roundUnreadable.ids = Set(first)
        let scheduler = reading()
        try await unreadableRun(scheduler, 1, reason: Self.roundTwoUnreadable)
        try await unreadableRun(scheduler, 2, reason: Self.roundTwoUnreadable)

        roundUnreadable.ids = []
        rounds.roundTwoErrors = [ThemeRoundError.server(503)]
        await scheduler.appBecameActive()
        XCTAssertEqual(lastNight?.outcome, .unavailable)
        XCTAssertTrue(themeTries.load().isEmpty)
        XCTAssertEqual(state.load().repeatUnreadable, ["first": 2], "an outage says nothing of the photos")

        clock.advance(PushScheduler.repeatBackoff)
        roundUnreadable.ids = Set(first)
        await scheduler.appBecameActive()
        XCTAssertEqual(Set(themeTries.load().keys), ["first"], "the third unreadable ending in a row")
        XCTAssertNil(state.load().repeatUnreadable)
        XCTAssertEqual(lastNight?.outcome, .owed)
    }

    /// A rest for another reason (here a refused call) starts the count over.
    func testRefusalRestartsTheCount() async throws {
        let first = try twoThemes()
        roundUnreadable.ids = Set(first)
        let scheduler = reading()
        try await unreadableRun(scheduler, 1, reason: Self.roundTwoUnreadable)

        roundUnreadable.ids = []
        rounds.roundTwoErrors = [ThemeRoundError.badRequest]
        await scheduler.appBecameActive()
        XCTAssertEqual(Set(themeTries.load().keys), ["first"])
        XCTAssertNil(state.load().repeatUnreadable)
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
        XCTAssertEqual(state.load().repeatUnreadable, ["first": 1], file: file, line: line)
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

    // MARK: - Stored state

    func testStateSavedBeforeTheCountLoads() throws {
        let old = #"{"lastRunLeftDaysUnfilled":false,"outstanding":{},"repeatUnavailableAt":"2026-11-01T10:00:00Z"}"#
        let decoded = try TriggerMemory.decoder.decode(SchedulerState.self, from: Data(old.utf8))
        XCTAssertNil(decoded.repeatUnreadable)
        XCTAssertNotNil(decoded.repeatUnavailableAt)
        var state = decoded
        state.repeatUnreadable = ["first": 2]
        let back = try TriggerMemory.decoder.decode(SchedulerState.self, from: TriggerMemory.encoder.encode(state))
        XCTAssertEqual(back, state)
    }

    func testClearAllForgetsTheCounts() async throws {
        try state.update { $0.repeatUnreadable = ["first": 2] }
        await scheduler().clearAll()
        XCTAssertNil(state.load().repeatUnreadable)
    }
}

/// A set of photo ids a fake reader can be asked about from any task.
private final class PhotoSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Set<String> = []

    var ids: Set<String> {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func contains(_ id: String) -> Bool { lock.withLock { stored.contains(id) } }
}
