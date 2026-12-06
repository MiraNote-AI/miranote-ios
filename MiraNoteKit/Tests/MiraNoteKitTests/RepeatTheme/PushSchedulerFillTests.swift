import XCTest
@testable import MiraNoteKit

/// Repeat themes fill the nights no life fragment takes (spec J2, I4).
final class PushSchedulerFillTests: PushSchedulerThemeCase {
    /// Theme photos only in the theme store: no life fragment forms, every night is empty.
    private func seedThemes(_ specs: [(String, Int)]) throws {
        var rows: [ThemeRow] = []
        for (prefix, count) in specs {
            let ids = try seed(prefix, days: Array(10..<(10 + count)))
            rows.append(big(prefix, name: prefix.uppercased(), members: ids))
        }
        try themeLibrary.save(rows)
    }

    /// Hidden photos never form a life fragment; the theme code still reads them.
    private func hideFromLife() {
        library.assetsList = library.assetsList.map {
            LibraryAsset(id: $0.id, takenAt: $0.takenAt, location: $0.location, isFavorite: $0.isFavorite,
                         isEdited: $0.isEdited, isScreenshot: $0.isScreenshot, isHidden: true, isVideo: $0.isVideo,
                         originalFilename: $0.originalFilename, burstId: $0.burstId)
        }
    }

    func testNoLifeFragmentsRepeatThemesFillNightsDifferentThemes() async throws {
        try seedThemes([("a", 12), ("b", 11)])
        hideFromLife()
        await scheduler().appBecameActive()
        let themes = activeRepeat.map { $0.themeId ?? "" }
        XCTAssertEqual(themes.count, 2, "each theme once: never the same theme twice")
        XCTAssertEqual(Set(themes), ["a", "b"])
        let run = try XCTUnwrap(log.runs().first)
        XCTAssertEqual(run.scheduledDays, activeRepeat.map { slotDay($0.scheduledFor) }.sorted())
        XCTAssertEqual(run.scheduledDays.count, 2)
        for day in run.scheduledDays { XCTAssertNil(run.emptyDays[day]) }
        XCTAssertEqual(run.emptyDays.count, 5)
        XCTAssertEqual(run.repeatNights?.filter { $0.outcome == .scheduled }.count, 2)
        XCTAssertEqual(run.repeatNights?.map(\.slotDay), run.repeatNights?.map(\.slotDay).sorted())
    }

    /// I4: a filled gap that fails pushes nothing.
    func testFillFailureLeavesNightEmpty() async throws {
        try seedThemes([("a", 12)])
        hideFromLife()
        client.scripts[FakeClient.repeatDate] = [.rejected]
        await scheduler().appBecameActive()
        XCTAssertTrue(activeRepeat.isEmpty)
        XCTAssertTrue(active.isEmpty)
        XCTAssertTrue(notifier.scheduled.isEmpty)
        let run = try XCTUnwrap(log.runs().first)
        XCTAssertEqual(run.scheduledDays, [])
        XCTAssertEqual(run.emptyDays.count, 7)
        XCTAssertEqual(Set(themeTries.load().keys), ["a"], "the rejected theme rests")
        XCTAssertEqual(run.repeatNights?.first?.outcome, .owed)
    }

    func testFillSkippedAfterUnavailable() async throws {
        try seedThemes([("a", 12), ("b", 11)])
        hideFromLife()
        rounds.roundTwoErrors = [ThemeRoundError.unreachable]
        await scheduler().appBecameActive()
        XCTAssertTrue(active.isEmpty)
        XCTAssertEqual(rounds.roundTwoRequests.count, 1, "the first fill turn is unavailable: no more calls")
        XCTAssertTrue(themeTries.load().isEmpty)
        XCTAssertEqual(log.runs().first?.repeatNights?.map(\.outcome), [.unavailable])
    }
}
