import XCTest
@testable import MiraNoteKit

/// The app suspended in the middle of a theme's photo reads (final review
/// m1): on resume the read limits have long passed, so the reads give
/// nothing. That says nothing of the photos: the turn holds back like an
/// outage and is not counted with the unreadable endings. A read that
/// gives up on time, as the clock sees it, is unreadable as before.
final class PushSchedulerRepeatSuspendedTests: PushSchedulerTroubleCase {
    /// How long the app stays suspended in the middle of a read here: far
    /// past any read limit, as the clock sees it.
    private static let suspension: TimeInterval = 3600

    /// The turn ended as an outage: held back from within the run, nothing
    /// counted, nothing rests.
    private func assertHeldBackUncounted(since began: Date, reason: String,
                                         file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(themeTries.load().isEmpty, "First does not rest", file: file, line: line)
        XCTAssertNil(state.load().repeatTroubles, "nothing counted", file: file, line: line)
        let since = try XCTUnwrap(state.load().repeatUnavailableAt, "held back", file: file, line: line)
        XCTAssertTrue((began...clock.now).contains(since), file: file, line: line)
        XCTAssertEqual(lastNight?.outcome, .unavailable, file: file, line: line)
        XCTAssertEqual(lastNight?.tries.last, reason, file: file, line: line)
    }

    /// The app is suspended in the middle of round 2's first read: on
    /// resume its limit has long passed and no photo comes back. The reads
    /// say nothing of the photos: an outage, not an unreadable ending.
    func testRoundTwoReadsLostToASuspensionHoldBackWithoutCounting() async throws {
        let first = try twoThemes()
        let suspended = PhotoSwitch()
        suspended.ids = Set(first)
        let clock = self.clock!
        let scheduler = makeScheduler(themeEngine: engine(imageData: { id in
            if suspended.contains(id) {
                suspended.ids = []
                clock.advance(Self.suspension)
            }
            return nil
        }))
        let began = clock.now
        await scheduler.appBecameActive()
        try assertHeldBackUncounted(
            since: began, reason: "First: no photo was read for round 2 before the app was suspended")
        XCTAssertTrue(rounds.roundTwoRequests.isEmpty, "no call sent")
    }

    /// Round 2's reads never answer and each gives up on time, as the clock
    /// sees it: unreadable, as before.
    func testRoundTwoReadsGivingUpOnTimeStayUnreadable() async throws {
        try twoThemes()
        let clock = self.clock!
        let limit: TimeInterval = 0.05
        let scheduler = makeScheduler(themeEngine: engine(imageData: { _ in
            clock.advance(limit)
            try? await Task.sleep(for: .seconds(3600))
            return nil
        }, reads: (timeout: limit, budget: 30)))
        await scheduler.appBecameActive()
        XCTAssertEqual(state.load().repeatTroubles, ["first": 1])
        XCTAssertEqual(lastNight?.outcome, .unavailable)
        XCTAssertEqual(lastNight?.tries.last, Self.roundTwoUnreadable)
    }

    /// The app is suspended in the middle of one of round 2's reads, which
    /// gives nothing on resume; the budget is not spent and the call goes
    /// on the 11 days read. An answer leaving under 5 days is an outage,
    /// not a judgment that rests First: the lost photo may be what is missing.
    func testShortAnswerAfterOneReadLostToASuspensionHoldsBackWithoutCounting() async throws {
        let first = try twoThemes()
        let suspended = PhotoSwitch()
        suspended.ids = [first[0]]
        let clock = self.clock!
        let scheduler = makeScheduler(themeEngine: engine(imageData: { id in
            guard suspended.contains(id) else { return PushSchedulerThemeCase.bigJPEG }
            suspended.ids = []
            clock.advance(Self.suspension)
            return nil
        }))
        rounds.roundTwoReply = { request, _ in
            FakeRoundClient.roundTwoAnswer(request, notBelonging: Set(5...max(5, request.photos.count)))
        }
        let began = clock.now
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.first?.photos.count, 11, "every day but the lost one")
        try assertHeldBackUncounted(
            since: began, reason: "First: 4 days left after round 2 on the photos read before the app was suspended")
    }

    /// The app is suspended after round 2's first read, and on resume the
    /// read budget is spent: the call goes on the 6 days read, and the
    /// answer leaving under 5 days is an outage, not an unreadable ending.
    func testShortAnswerOnReadsCutAfterASuspensionHoldsBackWithoutCounting() async throws {
        try twoThemes()
        let quick = Set((16...21).map { "f-\($0)" })
        let suspended = PhotoSwitch()
        suspended.ids = quick
        let clock = self.clock!
        let scheduler = makeScheduler(themeEngine: engine(imageData: { id in
            if suspended.contains(id) {
                suspended.ids = []
                clock.advance(Self.suspension)
            }
            if quick.contains(id) { return PushSchedulerThemeCase.bigJPEG }
            try? await Task.sleep(for: .seconds(3600))
            return nil
        }, reads: (timeout: 30, budget: 0.3)))
        rounds.roundTwoReply = { request, _ in FakeRoundClient.roundTwoAnswer(request, notBelonging: [1, 2]) }
        let began = clock.now
        await scheduler.appBecameActive()
        XCTAssertEqual(rounds.roundTwoRequests.first?.photos.count, 6, "the 6 days read before the budget ran out")
        try assertHeldBackUncounted(
            since: began, reason: "First: 4 days left after round 2 on the photos read before the app was suspended")
    }

    /// The app is suspended in the middle of reading First's photos for the
    /// compose: an outage, not an unreadable ending.
    func testComposeReadsLostToASuspensionHoldBackWithoutCounting() async throws {
        let first = try twoThemes()
        library.unreadable = Set(first)
        let suspended = PhotoSwitch()
        suspended.ids = Set(first)
        let clock = self.clock!
        library.onRead = { id in
            guard suspended.contains(id) else { return }
            suspended.ids = []
            clock.advance(Self.suspension)
        }
        let scheduler = reading()
        let began = clock.now
        await scheduler.appBecameActive()
        try assertHeldBackUncounted(since: began, reason: "First: \(ComposeSession.suspendedMessage)")
        XCTAssertTrue(client.repeatMetas.isEmpty, "nothing sent")
    }

    /// First's photos give nothing for the compose, each read as long as
    /// its limit by the clock: unreadable, as before.
    func testComposeReadsGivingUpOnTimeStayUnreadable() async throws {
        let first = Set(try twoThemes())
        library.unreadable = first
        let clock = self.clock!
        library.onRead = { id in
            if first.contains(id) { clock.advance(ComposeSession.readTimeout) }
        }
        let scheduler = reading()
        await scheduler.appBecameActive()
        XCTAssertEqual(state.load().repeatTroubles, ["first": 1])
        XCTAssertEqual(lastNight?.outcome, .unavailable)
        XCTAssertEqual(lastNight?.tries.last, "First: \(ComposeSession.unreadableMessage)")
    }
}
