import XCTest
@testable import MiraNoteKit

/// Round 2 or the compose erring on a theme's request (owner decision C,
/// 12-02): not a judgment of the theme, so it holds the repeat turns back
/// like an outage and counts with the unreadable endings; the third such
/// ending in a row, in any mix, rests the theme.
final class PushSchedulerRepeatErrorTests: PushSchedulerTroubleCase {
    /// "First: round 2 call failed (...)", as the night's tries say it.
    private static func roundTwoError(_ error: ThemeRoundError) -> String {
        "First: \(RoundTwoFailure.call(error).text)"
    }

    private static let modelError = ThemeRoundError.model(reason: "model_error", usage: FakeRoundClient.usage)

    func testRoundTwoModelErrorThreeTimesRestsTheTheme() async throws {
        try twoThemes()
        let scheduler = scheduler()
        let reason = Self.roundTwoError(Self.modelError)
        for count in 1...2 {
            rounds.roundTwoErrors = [Self.modelError]
            try await troubledRun(scheduler, count, reason: reason)
        }
        let held = state.load().repeatUnavailableAt

        rounds.roundTwoErrors = [Self.modelError]
        await scheduler.appBecameActive()
        try assertRested(since: held, reason: reason)
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First", "First", "First"])

        // An hour on, inside the old backoff had one been set: the next candidate.
        clock.advance(PushScheduler.fullRunInterval)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name).last, "Second")
        XCTAssertEqual(row(on: slots[0])?.themeId, "second")
    }

    func testCompose422ThreeTimesRestsTheTheme() async throws {
        try twoThemes()
        let scheduler = scheduler()
        let stop = ComposeSession.stop(for: ComposeError.server(422))
        let reason = "First: \(PushScheduler.describe(stop.attempt))"
        for count in 1...2 {
            client.repeatPollErrors = [.server(422)]
            try await troubledRun(scheduler, count, reason: reason)
        }
        let held = state.load().repeatUnavailableAt

        client.repeatPollErrors = [.server(422)]
        await scheduler.appBecameActive()
        try assertRested(since: held, reason: reason)
        XCTAssertEqual(client.repeatMetas.count, 3, "round 2 passed and the compose was asked each time")

        clock.advance(PushScheduler.fullRunInterval)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name).last, "Second")
        XCTAssertEqual(row(on: slots[0])?.themeId, "second")
    }

    /// Unreadable photos and errors (a model error with no reason too)
    /// count in one row.
    func testErrorsAndUnreadableEndingsCountTogether() async throws {
        let first = try twoThemes()
        roundUnreadable.ids = Set(first)
        let scheduler = reading()
        try await troubledRun(scheduler, 1, reason: Self.roundTwoUnreadable)

        roundUnreadable.ids = []
        rounds.roundTwoErrors = [ThemeRoundError.badRequest]
        try await troubledRun(scheduler, 2, reason: Self.roundTwoError(.badRequest))
        let held = state.load().repeatUnavailableAt

        let blank = ThemeRoundError.model(reason: "", usage: FakeRoundClient.usage)
        rounds.roundTwoErrors = [blank]
        await scheduler.appBecameActive()
        try assertRested(since: held, reason: Self.roundTwoError(blank))
    }

    func testPassingTryAfterAnErrorRestartsTheCount() async throws {
        try twoThemes()
        let scheduler = scheduler()
        rounds.roundTwoErrors = [ThemeRoundError.badRequest]
        try await troubledRun(scheduler, 1, reason: Self.roundTwoError(.badRequest))

        await scheduler.appBecameActive()
        XCTAssertEqual(row(on: slots[0])?.themeId, "first")
        XCTAssertNil(state.load().repeatTroubles, "a scheduled push starts the count over")
        XCTAssertTrue(themeTries.load().isEmpty)
    }

    /// The model down for every call, every night empty of life fragments
    /// (hidden photos): one run asks round 2 once, rests no theme and holds
    /// the turns back, so the fill pass stops there.
    func testModelOutageAsksOnceAndRestsNoTheme() async throws {
        var rows: [ThemeRow] = []
        for (index, prefix) in ["a", "b", "c", "d", "e", "f"].enumerated() {
            let ids = try seed(prefix, days: Array((10 + index * 15)...(21 + index * 15)))
            rows.append(big(prefix, name: prefix.uppercased(), members: ids))
        }
        try themeLibrary.save(rows)
        library.assetsList = library.assetsList.map {
            LibraryAsset(id: $0.id, takenAt: $0.takenAt, location: $0.location, isFavorite: $0.isFavorite,
                         isEdited: $0.isEdited, isScreenshot: $0.isScreenshot, isHidden: true, isVideo: $0.isVideo,
                         originalFilename: $0.originalFilename, burstId: $0.burstId)
        }
        rounds.roundTwoErrors = Array(repeating: Self.modelError, count: 30)
        let scheduler = scheduler()
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.count, 1)
        XCTAssertTrue(themeTries.load().isEmpty, "no theme rests")
        XCTAssertEqual(state.load().repeatUnavailableAt, start)
        XCTAssertEqual(state.load().repeatTroubles?.values.sorted(), [1])
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable])

        clock.advance(PushScheduler.fullRunInterval)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "held back")
        XCTAssertTrue(themeTries.load().isEmpty)
    }

    // MARK: - A compose job that failed

    /// The night's tries on a failed compose job (`FakeClient.failedMessage`).
    private static let jobFailed = "First: failed"

    /// The compose job ended error / model_error (the model failed on the
    /// theme's photos, or the job crashed): an error on the theme's
    /// request, as round 2's model error is.
    func testComposeJobModelErrorThreeTimesRestsTheTheme() async throws {
        try twoThemes()
        let scheduler = scheduler()
        client.scripts[FakeClient.repeatDate] = [.failed("model_error")]
        for count in 1...2 {
            try await troubledRun(scheduler, count, reason: Self.jobFailed)
        }
        let held = state.load().repeatUnavailableAt

        await scheduler.appBecameActive()
        try assertRested(since: held, reason: Self.jobFailed)
        XCTAssertEqual(client.repeatMetas.count, 3, "round 2 passed and the compose was asked each time")

        // Three hours on, as each run before: the next candidate.
        clock.advance(PushScheduler.repeatBackoff)
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), ["First", "First", "First", "Second"])
    }

    /// A job refused as bad_request counts; a job answer that does not
    /// decode (bad_response) or a reason this build does not know is an
    /// outage, which keeps the count as it is.
    func testComposeJobBadRequestCountsAndUnknownReasonsDoNot() async throws {
        try twoThemes()
        let scheduler = scheduler()
        client.scripts[FakeClient.repeatDate] = [.failed("bad_request")]
        try await troubledRun(scheduler, 1, reason: Self.jobFailed)

        for reason in [LiveComposeClient.badResponse, "overloaded"] {
            client.scripts[FakeClient.repeatDate] = [.failed(reason)]
            await scheduler.appBecameActive()
            XCTAssertEqual(lastNight?.outcome, .unavailable, reason)
            XCTAssertEqual(state.load().repeatTroubles, ["first": 1], reason)
            XCTAssertTrue(themeTries.load().isEmpty, reason)
            clock.advance(PushScheduler.repeatBackoff)
        }
    }

    /// A compose job that timed out is an outage: run after run it holds
    /// the turns back and nothing rests.
    func testComposeJobTimeoutNeverRestsTheTheme() async throws {
        try twoThemes()
        let scheduler = scheduler()
        client.scripts[FakeClient.repeatDate] = [.timeoutError]
        for run in 1...4 {
            let began = clock.now
            await scheduler.appBecameActive()
            XCTAssertTrue(themeTries.load().isEmpty, "run \(run)")
            XCTAssertNil(state.load().repeatTroubles, "run \(run)")
            let since = try XCTUnwrap(state.load().repeatUnavailableAt, "run \(run)")
            XCTAssertTrue((began...clock.now).contains(since), "run \(run)")
            XCTAssertEqual(lastNight?.outcome, .unavailable, "run \(run)")
            clock.advance(PushScheduler.repeatBackoff)
        }
        XCTAssertEqual(rounds.roundTwoRequests.map(\.theme.name), Array(repeating: "First", count: 4))
    }

    func testPassingComposeAfterAJobModelErrorRestartsTheCount() async throws {
        try twoThemes()
        let scheduler = scheduler()
        client.scripts[FakeClient.repeatDate] = [.failed("model_error")]
        try await troubledRun(scheduler, 1, reason: Self.jobFailed)

        client.scripts[FakeClient.repeatDate] = nil
        await scheduler.appBecameActive()
        XCTAssertEqual(row(on: slots[0])?.themeId, "first")
        XCTAssertNil(state.load().repeatTroubles, "a scheduled push starts the count over")
        XCTAssertTrue(themeTries.load().isEmpty)
    }
}
