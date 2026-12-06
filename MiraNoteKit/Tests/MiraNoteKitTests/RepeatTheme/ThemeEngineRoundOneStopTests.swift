import Foundation
import XCTest
@testable import MiraNoteKit

/// Round 1 through an outage: the first call (round 1 or its shorten round)
/// that fails for a reason not about the pile ends the run's asks, as round
/// 2's chain does, and the asks left stay pending for the next run. A
/// failure about the pile itself (an unusable answer, its request refused,
/// the model failing on it other than by a timeout; round 2's
/// `isThemeError`) cools that pile only, and the others are still asked.
final class ThemeEngineRoundOneStopTests: XCTestCase {
    private var harness: ThemeHarness!

    override func setUp() {
        super.setUp()
        harness = ThemeHarness()
        harness.addTheme("x", base: 0, days: Array(1...6))
        harness.addTheme("y", base: 1, days: Array(1...6))
        harness.addTheme("z", base: 2, days: Array(1...6))
    }

    override func tearDown() {
        harness = nil
        super.tearDown()
    }

    private func run(_ engine: ThemeEngine) async -> ThemeRunReport {
        await engine.run(trigger: .foreground, deadline: nil)
    }

    private var named: [String] {
        harness.themes.load().filter { $0.kind == .big }.map(\.name).sorted()
    }

    func testAnUnreachableCallEndsTheRunsAsksAndLeavesThemPending() async {
        await assertFirstFailedCallEndsTheAsks(.unreachable)
    }

    func testAMissingEndpointEndsTheRunsAsksAndLeavesThemPending() async {
        await assertFirstFailedCallEndsTheAsks(.server(404))
    }

    func testAModelTimeoutEndsTheRunsAsksAndLeavesThemPending() async {
        await assertFirstFailedCallEndsTheAsks(.model(reason: "timeout", usage: FakeRoundClient.usage))
    }

    func testARefusedRequestCoolsItsPileAndTheOthersAreAsked() async {
        harness.client.roundOneErrors = [ThemeRoundError.badRequest]
        await assertOnlyThePileCools()
    }

    func testAModelErrorCoolsItsPileAndTheOthersAreAsked() async {
        harness.client.roundOneErrors = [ThemeRoundError.model(reason: "model_error", usage: FakeRoundClient.usage)]
        await assertOnlyThePileCools()
    }

    func testARefusedShortenRequestCoolsItsPileAndTheOthersAreAsked() async {
        harness.client.roundOneReply = { _, number in
            let name = number == 1 ? "Abcdefghijk" : "Theme\(number)"
            return #"{"sensitive": false, "pile_name": "\#(name)", "chosen": "none", "groups": []}"#
        }
        harness.client.shortenErrors = [ThemeRoundError.badRequest]
        await assertOnlyThePileCools()
        XCTAssertEqual(harness.client.shortenItems.count, 1)
    }

    /// The first pile's ask failed on its own request: that pile alone cools
    /// down, the 2 others are asked and named in the same run.
    private func assertOnlyThePileCools(file: StaticString = #filePath, line: UInt = #line) async {
        let report = await run(harness.engine())
        XCTAssertEqual(harness.client.roundOneRequests.count, 3, "the other piles are still asked",
                       file: file, line: line)
        XCTAssertEqual(report.asked, 3, file: file, line: line)
        XCTAssertEqual(named, ["Theme2", "Theme3"], file: file, line: line)
        XCTAssertEqual(harness.cooldown.load().count, 1, "only the first pile cools down", file: file, line: line)
        XCTAssertFalse(report.failures.contains { $0.contains("asks left") }, "\(report.failures)",
                       file: file, line: line)
    }

    private func assertFirstFailedCallEndsTheAsks(_ error: ThemeRoundError, file: StaticString = #filePath,
                                                  line: UInt = #line) async {
        harness.client.roundOneErrors = [error]
        let engine = harness.engine()
        let report = await run(engine)
        XCTAssertEqual(report.piles.count, 3, file: file, line: line)
        XCTAssertEqual(harness.client.roundOneRequests.count, 1, "one request, then no more this run",
                       file: file, line: line)
        XCTAssertEqual(report.asked, 1, file: file, line: line)
        XCTAssertTrue(report.failures.contains { $0.hasSuffix("2 asks left for the next run") }, "\(report.failures)",
                      file: file, line: line)
        XCTAssertTrue(named.isEmpty, "no pile named", file: file, line: line)
        XCTAssertTrue(harness.cooldown.load().isEmpty, "a failed call cools no pile", file: file, line: line)

        // The backend is back: the 3 asks were left pending, unchanged.
        let next = await run(engine)
        XCTAssertEqual(harness.client.roundOneRequests.count, 4, file: file, line: line)
        XCTAssertEqual(next.asked, 3, file: file, line: line)
        XCTAssertEqual(named, ["Theme2", "Theme3", "Theme4"], file: file, line: line)
    }

    func testAFailedShortenCallAlsoEndsTheRunsAsks() async {
        harness.client.roundOneReply = { _, number in
            let name = number == 1 ? "Abcdefghijk" : "Theme\(number)"
            return #"{"sensitive": false, "pile_name": "\#(name)", "chosen": "none", "groups": []}"#
        }
        harness.client.shortenErrors = [ThemeRoundError.unreachable]
        let report = await run(harness.engine())
        XCTAssertEqual(harness.client.shortenItems.count, 1)
        XCTAssertEqual(harness.client.roundOneRequests.count, 1, "no other pile asked after the failed call")
        XCTAssertTrue(report.failures.contains { $0.hasSuffix("2 asks left for the next run") }, "\(report.failures)")
        XCTAssertTrue(named.isEmpty)
        XCTAssertTrue(harness.cooldown.load().isEmpty)
    }

    func testAnUnusableAnswerStillLetsTheOtherPilesBeAsked() async {
        harness.client.roundOneReply = { _, number in
            number == 1 ? "no json here"
                : #"{"sensitive": false, "pile_name": "Theme\#(number)", "chosen": "none", "groups": []}"#
        }
        let report = await run(harness.engine())
        XCTAssertEqual(harness.client.roundOneRequests.count, 3)
        XCTAssertEqual(report.asked, 3)
        XCTAssertEqual(named, ["Theme2", "Theme3"])
        XCTAssertEqual(harness.cooldown.load().count, 1, "only the unusable answer's pile cools down")
        XCTAssertFalse(report.failures.contains { $0.contains("asks left") })
    }
}
