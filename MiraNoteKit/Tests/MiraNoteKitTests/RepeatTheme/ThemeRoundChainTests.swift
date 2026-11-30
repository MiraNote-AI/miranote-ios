import XCTest
@testable import MiraNoteKit

/// The round-2 chain over ranked candidates (spec I1-I5): a candidate that
/// fails makes way for the next-ranked one, never for its big theme (11-29).
final class ThemeRoundChainTests: XCTestCase {
    private var harness: ThemeHarness!
    private var records: [String: ThemePhoto] = [:]
    private var library: [String: LibraryAsset] = [:]
    private var calendar: Calendar { harness.calendar }
    private static let zero = ThemeScore(days: 0, span: 0, recency: 0, user: 0, aesthetics: 0, total: 0,
                                         frozen: false)

    override func setUp() {
        super.setUp()
        harness = ThemeHarness()
        records = [:]
        library = [:]
    }

    override func tearDown() {
        harness = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    /// One photo `minutes` past noon UTC, `day` days before the harness start.
    @discardableResult
    private func photo(_ id: String, day: Int, minutes: Int = 0, aesthetics: Double = 0.5) -> String {
        let takenAt = harness.day(day).addingTimeInterval(Double(minutes) * 60)
        records[id] = ThemePhoto(id: id, takenAt: takenAt, location: nil, labels: [], aesthetics: aesthetics,
                                 faces: 0, isTheme: true,
                                 print: ThemePhoto.normalized(ThemeHarness.vector(base: 0, noise: day)),
                                 printRevision: 1)
        library[id] = LibraryAsset(id: id, takenAt: takenAt, location: nil, isFavorite: false, isEdited: false,
                                   isScreenshot: false, isHidden: false, isVideo: false, originalFilename: nil,
                                   burstId: nil)
        return id
    }

    /// One photo `<prefix>-<day>` a day.
    private func photos(_ prefix: String, days: [Int]) -> [String] {
        days.map { photo("\(prefix)-\($0)", day: $0) }
    }

    private func row(_ id: String, name: String, kind: ThemeRow.Kind = .small, parent: String? = "big",
                     members: [String], status: ThemeStatus = .active) -> ThemeRow {
        ThemeRow(id: id, kind: kind, parentId: kind == .small ? parent : nil, name: name, noun: "x",
                 samePart: "y", split: nil, status: status, center: nil, rule: nil, members: members,
                 lastAskedCount: 0, flagged: false, followRatio: nil, where: nil)
    }

    private func candidate(_ row: ThemeRow) -> ThemeCandidate {
        let days = Set(row.members.compactMap { records[$0]?.takenAt }
            .map { PushPhotoPicker.day($0, calendar: calendar) })
        return ThemeCandidate(row: row, photos: row.members, days: days.count, score: Self.zero)
    }

    private func context(_ rows: [ThemeRow], ledger: [LedgerEntry] = [],
                         lifeFragment: Set<String> = []) -> ThemePushContext {
        let calendar = calendar
        return ThemePushContext(rows: rows, records: records, library: library, ledger: ledger,
                                now: ThemeHarness.start, calendar: calendar,
                                days: records.mapValues { PushPhotoPicker.day($0.takenAt, calendar: calendar) },
                                repeatPushed: [], lifeFragment: lifeFragment)
    }

    private func run(_ ranked: [ThemeRow], rows: [ThemeRow], ledger: [LedgerEntry] = [], maxCalls: Int = 3,
                     isCurrent: @escaping @Sendable () async -> Bool = { true }) async -> ChainOutcome {
        await ThemeRoundChain.run(ranked.map(candidate), context: context(rows, ledger: ledger),
                                  engine: harness.engine(), maxCalls: maxCalls, isCurrent: isCurrent)
    }

    /// Round 2 takes the first two photos away from the themes named `short`,
    /// finds those named in `similar` like "Scale", and passes the rest.
    private func answer(short: Set<String> = [], similar: Set<String> = []) {
        harness.client.roundTwoReply = { request, _ in
            if short.contains(request.theme.name) {
                return FakeRoundClient.roundTwoAnswer(request, notBelonging: [1, 2])
            }
            if similar.contains(request.theme.name) {
                return FakeRoundClient.roundTwoAnswer(request, similar: ["Scale"])
            }
            return FakeRoundClient.roundTwoAnswer(request)
        }
    }

    private var asked: [String] { harness.client.roundTwoRequests.map(\.theme.name) }

    // MARK: - The chain

    func testShortSmallMovesToNextCandidateNotParent() async {
        let soup = photos("s", days: Array(10...15))
        let rice = photos("r", days: Array(20...25))
        let big = row("big", name: "Dinner", kind: .big, members: soup + rice)
        let soupRow = row("soup", name: "Soup", members: soup)
        let riceRow = row("rice", name: "Rice", members: rice)
        answer(short: ["Soup"])

        let outcome = await run([soupRow, riceRow], rows: [big, soupRow, riceRow])
        guard case .passed(let passed, let kept, let usages, let tries, let skipped) = outcome else {
            return XCTFail("\(outcome)")
        }
        XCTAssertEqual(asked, ["Soup", "Rice"], "the next-ranked candidate, not the big theme")
        XCTAssertEqual(passed.row.id, "rice")
        XCTAssertEqual(Set(kept), Set(rice))
        XCTAssertEqual(usages, [FakeRoundClient.usage, FakeRoundClient.usage])
        XCTAssertEqual(tries, ["Soup: 4 days left after round 2"])
        XCTAssertEqual(skipped, ["soup"], "the failed small theme is cooled down")

        // Alone, the small theme fails and its big theme is never asked.
        let alone = await run([soupRow], rows: [big, soupRow, riceRow])
        guard case .none(let aloneUsages, let aloneTries, let failed) = alone else { return XCTFail("\(alone)") }
        XCTAssertEqual(asked, ["Soup", "Rice", "Soup"])
        XCTAssertEqual(aloneUsages, [FakeRoundClient.usage])
        XCTAssertEqual(aloneTries, ["Soup: 4 days left after round 2"])
        XCTAssertEqual(failed, ["soup"])
    }

    func testSimilarMovesToNext() async {
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let second = row("b", name: "B", members: photos("b", days: Array(20...25)))
        answer(similar: ["A"])

        let outcome = await run([first, second], rows: [first, second])
        guard case .passed(let passed, _, let usages, let tries, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(asked, ["A", "B"])
        XCTAssertEqual(passed.row.id, "b")
        XCTAssertEqual(usages.count, 2)
        XCTAssertEqual(tries, ["A: too like Scale (same)"])

        let alone = await run([first], rows: [first, second])
        guard case .none(_, let aloneTries, let failed) = alone else { return XCTFail("\(alone)") }
        XCTAssertEqual(aloneTries, ["A: too like Scale (same)"])
        XCTAssertEqual(failed, ["a"], "a similar theme is cooled down")
    }

    func testUnderFiveDaysSkipsWithoutACall() async {
        let tiny = row("tiny", name: "Tiny", members: photos("t", days: [1, 2, 3]))
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let second = row("b", name: "B", members: photos("b", days: Array(20...25)))

        let outcome = await run([tiny, first], rows: [tiny, first])
        guard case .passed(let passed, _, let usages, let tries, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(asked, ["A"], "no call for three days of photos")
        XCTAssertEqual(passed.row.id, "a")
        XCTAssertEqual(usages, [FakeRoundClient.usage])
        XCTAssertEqual(tries, ["Tiny: 3 days of photos"])

        // A skip is not a call: with one call allowed, A is still asked.
        answer(short: ["A"])
        let limited = await run([tiny, first, second], rows: [tiny, first, second], maxCalls: 1)
        guard case .none(_, let limitedTries, let failed) = limited else { return XCTFail("\(limited)") }
        XCTAssertEqual(asked, ["A", "A"])
        XCTAssertEqual(limitedTries, ["Tiny: 3 days of photos", "A: 4 days left after round 2"])
        XCTAssertEqual(failed, ["tiny", "a"], "B is left untried, so not cooled")
    }

    func testAtMostThreeCalls() async {
        let rows = ["a", "b", "c", "d"].enumerated().map { index, id in
            row(id, name: id.uppercased(), members: photos(id, days: Array((10 * index + 10)...(10 * index + 15))))
        }
        answer(short: ["A", "B", "C", "D"])

        let outcome = await run(rows, rows: rows)
        guard case .none(let usages, let tries, let failed) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(asked, ["A", "B", "C"], "three round-2 calls at most")
        XCTAssertEqual(usages.count, 3)
        XCTAssertEqual(tries, ["A", "B", "C"].map { "\($0): 4 days left after round 2" })
        XCTAssertEqual(failed, ["a", "b", "c"])
    }

    func testCallFailureStopsWithUnavailable() async {
        let tiny = row("tiny", name: "Tiny", members: photos("t", days: [1, 2, 3]))
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let second = row("b", name: "B", members: photos("b", days: Array(20...25)))
        harness.client.roundTwoErrors = [ThemeRoundError.unreachable]

        let outcome = await run([tiny, first, second], rows: [tiny, first, second])
        guard case .unavailable(let usages, let tries, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(asked, ["A"], "no more calls this run")
        XCTAssertEqual(usages, [])
        XCTAssertEqual(tries, ["Tiny: 3 days of photos", "A: round 2 call failed (unreachable)"])

        // An answer that is not JSON stops it the same way.
        harness.client.roundTwoReply = { _, _ in "not json" }
        let notJSON = await run([first, second], rows: [first, second])
        guard case .unavailable(let spent, let reasons, let failed) = notJSON else { return XCTFail("\(notJSON)") }
        XCTAssertEqual(asked, ["A", "A"])
        XCTAssertEqual(spent, [FakeRoundClient.usage])
        XCTAssertEqual(reasons, ["A: round 2 answer not used (notJSON)"])
        XCTAssertEqual(failed, [], "the failed call cools nothing")
    }

    /// The candidates that failed before the one that passed are cooled down.
    func testPassAfterASimilarReportsItFailed() async {
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let second = row("b", name: "B", members: photos("b", days: Array(20...25)))
        answer(similar: ["A"])

        let outcome = await run([first, second], rows: [first, second])
        guard case .passed(let passed, _, _, _, let failed) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(passed.row.id, "b")
        XCTAssertEqual(failed, ["a"])
    }

    /// A failed call cools nothing itself, but the candidates that failed
    /// before it still are.
    func testUnavailableAfterAShortSkipReportsItFailed() async {
        let tiny = row("tiny", name: "Tiny", members: photos("t", days: [1, 2, 3]))
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let second = row("b", name: "B", members: photos("b", days: Array(20...25)))
        harness.client.roundTwoErrors = [ThemeRoundError.unreachable]

        let outcome = await run([tiny, first, second], rows: [tiny, first, second])
        guard case .unavailable(_, _, let failed) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(asked, ["A"])
        XCTAssertEqual(failed, ["tiny"], "not A, whose call failed, nor B, never tried")
    }

    /// No candidate image read (still in iCloud): the chain stops, naming
    /// the theme, with no call sent; the candidates before it still failed.
    func testUnreadablePhotosStopTheChainNamingTheTheme() async {
        let tiny = row("tiny", name: "Tiny", members: photos("t", days: [1, 2, 3]))
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let second = row("b", name: "B", members: photos("b", days: Array(20...25)))
        harness.imageData = { _ in nil }

        let outcome = await run([tiny, first, second], rows: [tiny, first, second])
        guard case .unreadable(let theme, let usages, let tries, let failed) = outcome else {
            return XCTFail("\(outcome)")
        }
        XCTAssertEqual(theme.id, "a")
        XCTAssertTrue(asked.isEmpty, "nothing to send")
        XCTAssertEqual(usages, [])
        XCTAssertEqual(tries, ["Tiny: 3 days of photos", "A: no photo could be read for round 2"])
        XCTAssertEqual(failed, ["tiny"], "not A, nor B, never tried")
    }

    func testNotCurrentIsCancelledBeforeACall() async {
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let outcome = await run([first], rows: [first], isCurrent: { false })
        guard case .cancelled = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(asked.isEmpty)
    }

    // MARK: - What each call is sent

    /// I1: one photo a day (the best of the day), at most 15, the days a
    /// life fragment used after the others.
    func testCandidatesOneADayMaxFifteenLifeFragmentLast() {
        var members: [String] = []
        var best: [Int: String] = [:]
        for day in 1...17 {
            members.append(photo("p-\(day)-weak", day: day, minutes: 0, aesthetics: 0.3))
            best[day] = photo("p-\(day)-best", day: day, minutes: 5, aesthetics: 0.9)
            members.append(best[day] ?? "")
        }
        let used: Set<String> = Set([2, 5, 9, 14].compactMap { best[$0] })
        let theme = row("a", name: "A", kind: .big, members: members)

        let sent = ThemeRoundChain.candidates(theme, photos: members, context: context([theme], lifeFragment: used))
        XCTAssertEqual(sent.count, PushPhotoPicker.maxCandidates)
        XCTAssertTrue(sent.allSatisfy { $0.hasSuffix("-best") }, "the best photo of each day")
        let others = (1...17).filter { ![2, 5, 9, 14].contains($0) }.sorted(by: >).compactMap { best[$0] }
        XCTAssertEqual(Array(sent.prefix(13)), others, "the other days first, by date")
        XCTAssertEqual(Array(sent.suffix(2)).allSatisfy(used.contains), true, "life-fragment days fill the rest")
        XCTAssertEqual(Array(sent.suffix(2)), [best[14], best[2]].compactMap { $0 }, "spaced, first and last kept")
    }

    /// I3: each call compares with other themes' repeat pushes of the last
    /// 60 days and every blocked theme.
    func testComparisonListsPushedSixtyDaysPlusAllBlocked() async {
        let first = row("a", name: "A", members: photos("a", days: Array(10...15)))
        let second = row("b", name: "B", members: photos("b", days: Array(20...25)))
        let scale = row("scale", name: "Scale", kind: .big, members: [], status: .blocked)
        let old = row("old", name: "Old", kind: .big, members: [], status: .blocked)
        let ledger = [
            repeatEntry("sky", name: "Sky", daysAgo: 30), repeatEntry("gone", name: "Gone", daysAgo: 90),
            repeatEntry("a", name: "A", daysAgo: 10)
        ]
        answer(short: ["A"])

        _ = await run([first, second], rows: [first, second, scale, old], ledger: ledger)
        let requests = harness.client.roundTwoRequests
        XCTAssertEqual(requests.map(\.pushed), [["Sky"], ["Sky", "A"]],
                       "within 60 days, never the theme's own pushes")
        XCTAssertEqual(requests.map(\.blocked), [["Scale", "Old"], ["Scale", "Old"]], "every blocked theme")
    }

    private func repeatEntry(_ themeId: String, name: String, daysAgo: Double) -> LedgerEntry {
        var entry = LedgerEntry(pushId: UUID().uuidString, isDebug: false, belongsTo: "2026-10-01", groupKey: "k",
                                photoIds: [], bucket: .other, place: nil, score: PushScheduler.themeScore,
                                body: "", question: "", questionType: "",
                                scheduledFor: ThemeHarness.start.addingTimeInterval(-daysAgo * 86_400))
        entry.mode = RepeatComposeMeta.mode
        entry.themeId = themeId
        entry.themeName = name
        return entry
    }
}
