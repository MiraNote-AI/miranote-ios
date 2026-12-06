import XCTest
@testable import MiraNoteKit

final class ThemeCandidatesTests: XCTestCase {
    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()
    private let slot = Date(timeIntervalSince1970: 20_000 * 86_400 + 12 * 3_600)

    private var records: [String: ThemePhoto] = [:]
    private var library: [String: LibraryAsset] = [:]

    override func setUp() {
        super.setUp()
        records = [:]
        library = [:]
    }

    private func date(daysAgo: Int) -> Date { slot.addingTimeInterval(-Double(daysAgo) * 86_400) }

    /// Adds one photo taken `daysAgo` before the slot; returns its id.
    @discardableResult
    private func photo(_ id: String, daysAgo: Int, faces: Int = 0, labels: [LabelScore] = [],
                       aesthetics: Double? = nil, marked: Bool = false) -> String {
        records[id] = ThemePhoto(id: id, takenAt: date(daysAgo: daysAgo), location: nil, labels: labels,
                                 aesthetics: aesthetics, faces: faces, isTheme: true, print: Data(), printRevision: 1)
        library[id] = LibraryAsset(id: id, takenAt: date(daysAgo: daysAgo), location: nil, isFavorite: marked,
                                   isEdited: false, isScreenshot: false, isHidden: false, isVideo: false,
                                   originalFilename: nil, burstId: nil)
        return id
    }

    /// `count` photos, one per day, the newest `newest` days ago.
    private func photos(_ prefix: String, count: Int, newest: Int = 1, faces: Int = 0) -> [String] {
        (0..<count).map { photo("\(prefix)\($0)", daysAgo: newest + $0, faces: faces) }
    }

    private func row(_ id: String, kind: ThemeRow.Kind = .big, parent: String? = nil, name: String = "n",
                     status: ThemeStatus = .active, members: [String]) -> ThemeRow {
        ThemeRow(id: id, kind: kind, parentId: parent, name: name, noun: "x", samePart: "y", split: nil,
                 status: status, center: nil, rule: nil, members: members, lastAskedCount: 0, flagged: false,
                 followRatio: nil, where: nil)
    }

    private func ranked(_ rows: [ThemeRow], occupied: Set<String> = [], excluded: Set<String> = [],
                        everPushed: Set<String> = []) -> [ThemeCandidate] {
        ThemeCandidates.ranked(rows: rows, records: records, library: library, occupied: occupied,
                               excluded: excluded, everPushed: everPushed, at: slot, calendar: calendar)
    }

    private func score(_ ids: [String], frozen: Bool = false) -> ThemeScore {
        ThemeCandidates.score(photos: ids, records: records, library: library, frozen: frozen, at: slot,
                              calendar: calendar)
    }

    func testDaysCountedAfterOccupiedPhotos() {
        let six = photos("a", count: 6)
        XCTAssertTrue(ranked([row("a", members: six)], occupied: Set(six.prefix(2))).isEmpty)
        let seven = photos("b", count: 7)
        let result = ranked([row("b", members: seven)], occupied: Set(seven.prefix(2)))
        XCTAssertEqual(result.map(\.days), [5])
        XCTAssertEqual(result.first?.photos.count, 5)
    }

    func testPhotosWithoutRecordOrAssetDoNotCount() {
        var ids = photos("a", count: 5)
        library["a0"] = nil
        XCTAssertTrue(ranked([row("a", members: ids)]).isEmpty)
        ids = photos("b", count: 5)
        records["b0"] = nil
        XCTAssertTrue(ranked([row("b", members: ids)]).isEmpty)
    }

    func testBigThemeOnlyWithoutEligibleSmall() {
        let big = row("big", members: photos("m", count: 10))
        let small = row("small", kind: .small, parent: "big", members: photos("s", count: 6))
        XCTAssertEqual(ranked([big, small]).map(\.row.id), ["small"])
        let short = row("small", kind: .small, parent: "big", members: photos("t", count: 4))
        XCTAssertEqual(ranked([big, short]).map(\.row.id), ["big"])
    }

    func testBigThemeIsNotHeldBackByAnotherFamilysSmall() {
        let other = row("other", members: photos("o", count: 6))
        let otherSmall = row("os", kind: .small, parent: "other", members: photos("p", count: 6))
        let lone = row("lone", members: photos("l", count: 6, newest: 200))
        let ids = ranked([other, otherSmall, lone]).map(\.row.id)
        XCTAssertTrue(ids.contains("lone"))
        XCTAssertFalse(ids.contains("other"))
    }

    func testBlockedSensitiveRetiredAndChildOfBlockedAreOut() {
        let blocked = row("blocked", status: .blocked, members: photos("a", count: 6))
        let sensitive = row("sensitive", status: .sensitive, members: photos("b", count: 6))
        let retired = row("retired", status: .retired, members: photos("c", count: 6))
        let unnamed = row("unnamed", name: "", members: photos("d", count: 6))
        let parentB = row("pb", status: .blocked, members: photos("e", count: 6))
        let childB = row("cb", kind: .small, parent: "pb", members: photos("f", count: 6))
        let parentS = row("ps", status: .sensitive, members: photos("g", count: 6))
        let childS = row("cs", kind: .small, parent: "ps", members: photos("h", count: 6))
        let excluded = row("ex", members: photos("i", count: 6))
        let fine = row("fine", members: photos("j", count: 6))
        let all = [blocked, sensitive, retired, unnamed, parentB, childB, parentS, childS, excluded, fine]
        XCTAssertEqual(ranked(all, excluded: ["ex"]).map(\.row.id), ["fine"])
    }

    func testStaleCompanionCutsAt60Days() {
        let faces = photos("p", count: 6, newest: 59, faces: 1)
        XCTAssertEqual(ranked([row("t", members: faces)]).count, 1)
        let old = photos("q", count: 6, newest: 61, faces: 1)
        XCTAssertTrue(ranked([row("u", members: old)]).isEmpty)
        let fresh = photo("q-new", daysAgo: 3)
        XCTAssertEqual(ranked([row("u", members: old + [fresh])]).count, 1)
        // exactly half people: stays in
        let half = (0..<3).map { photo("h\($0)", daysAgo: 70 + $0, faces: 1) }
            + (0..<3).map { photo("n\($0)", daysAgo: 80 + $0) }
        XCTAssertEqual(ranked([row("half", members: half)]).count, 1)
        // a people label at present confidence counts, a weak one does not
        let labelled = (0..<6).map {
            photo("l\($0)", daysAgo: 70 + $0, labels: [LabelScore(id: "adult", confidence: 0.3)])
        }
        XCTAssertTrue(ranked([row("lab", members: labelled)]).isEmpty)
        let weak = (0..<6).map {
            photo("w\($0)", daysAgo: 70 + $0, labels: [LabelScore(id: "adult", confidence: 0.29)])
        }
        XCTAssertEqual(ranked([row("weak", members: weak)]).count, 1)
        let animals = (0..<6).map {
            photo("an\($0)", daysAgo: 70 + $0, labels: [LabelScore(id: "feline", confidence: 0.9)])
        }
        XCTAssertTrue(ranked([row("cat", members: animals)]).isEmpty)
    }

    func testScorePartsAndWeights() {
        let ten = (0..<10).map { photo("a\($0)", daysAgo: 14 + $0 * 2) }
        XCTAssertEqual(score(ten).days, 0.125, accuracy: 1e-9)
        XCTAssertEqual(score(ten).span, 18.0 / 90 * 0.2, accuracy: 1e-9)
        let spread = [photo("s0", daysAgo: 14), photo("s1", daysAgo: 59)]
        XCTAssertEqual(score(spread).span, 0.10, accuracy: 1e-9)

        XCTAssertEqual(score([photo("r14", daysAgo: 14)]).recency, 0.20, accuracy: 1e-9)
        XCTAssertEqual(score([photo("r3", daysAgo: 3)]).recency, 0.20, accuracy: 1e-9)
        XCTAssertEqual(score([photo("r120", daysAgo: 120)]).recency, 0.04, accuracy: 1e-9)
        XCTAssertEqual(score([photo("r200", daysAgo: 200)]).recency, 0.04, accuracy: 1e-9)
        XCTAssertEqual(score([photo("r67", daysAgo: 67)]).recency, 0.12, accuracy: 1e-9)

        let marked = [photo("u0", daysAgo: 5, marked: true), photo("u1", daysAgo: 6), photo("u2", daysAgo: 7)]
        XCTAssertEqual(score(marked).user, 0.2 / 3, accuracy: 1e-4)
        let edited = LibraryAsset(id: "u1", takenAt: nil, location: nil, isFavorite: false, isEdited: true,
                                  isScreenshot: false, isHidden: false, isVideo: false, originalFilename: nil,
                                  burstId: nil)
        library["u1"] = edited
        XCTAssertEqual(score(marked).user, 0.2 * 2 / 3, accuracy: 1e-9)

        let nice = [photo("e0", daysAgo: 5, aesthetics: 0.8), photo("e1", daysAgo: 6, aesthetics: 0.8)]
        XCTAssertEqual(score(nice).aesthetics, 0.12, accuracy: 1e-9)
        let missing = [photo("m0", daysAgo: 5)]
        XCTAssertEqual(score(missing).aesthetics, 0.075, accuracy: 1e-9)

        let all = score(ten)
        XCTAssertEqual(all.total, all.days + all.span + all.recency + all.user + all.aesthetics, accuracy: 1e-9)
        XCTAssertFalse(all.frozen)
    }

    func testFrozenHalvesTotal() {
        let ids = photos("f", count: 6)
        let normal = score(ids)
        let frozen = score(ids, frozen: true)
        XCTAssertTrue(frozen.frozen)
        XCTAssertEqual(frozen.total, normal.total * 0.5, accuracy: 1e-9)
        XCTAssertEqual(frozen.days, normal.days, accuracy: 1e-9)
        let result = ranked([row("fz", status: .frozen, members: ids)])
        XCTAssertEqual(result.first?.score.total ?? 0, normal.total * 0.5, accuracy: 1e-9)
    }

    func testRankingOrderAndTies() {
        let high = row("high", members: photos("h", count: 12))
        let low = row("low", members: photos("l", count: 6, newest: 100))
        XCTAssertEqual(ranked([low, high]).map(\.row.id), ["high", "low"])
        // identical shape: tie goes to the id
        let first = row("a", members: photos("x", count: 6))
        let second = row("b", members: photos("y", count: 6))
        XCTAssertEqual(ranked([second, first]).map(\.row.id), ["a", "b"])
    }

    func testOverlapKeepsHigherScoreOnlyWhenNeitherPushed() {
        let shared = photos("s", count: 12)
        let strong = row("strong", members: shared)
        // weaker: 10 photos, 4 shared (40%)
        let weakOwn = (0..<6).map { photo("w\($0)", daysAgo: 12 + $0) }
        let weak40 = row("weak", members: Array(shared.prefix(4)) + weakOwn)
        XCTAssertEqual(ranked([strong, weak40]).map(\.row.id), ["strong"])
        let weak30 = row("weak", members: Array(shared.prefix(3)) + weakOwn + [photo("w6", daysAgo: 18)])
        XCTAssertEqual(ranked([strong, weak30]).map(\.row.id), ["strong", "weak"])
        XCTAssertEqual(ranked([strong, weak40], everPushed: ["weak"]).map(\.row.id), ["strong", "weak"])
        XCTAssertEqual(ranked([strong, weak40], everPushed: ["strong"]).map(\.row.id), ["strong", "weak"])
    }

    /// 6 of 20 is exactly 0.3: not over it, so both stay; 7 of 20 is over.
    func testOverlapAtExactlyThreeTenthsStaysIn() {
        let shared = photos("s", count: 24)
        let strong = row("strong", members: shared)
        let own = (0..<14).map { photo("w\($0)", daysAgo: 30 + $0) }
        let six = row("weak", members: Array(shared.prefix(6)) + own)
        XCTAssertEqual(Set(ranked([strong, six]).map(\.row.id)), ["strong", "weak"])
        let seven = row("weak", members: Array(shared.prefix(7)) + own.dropLast())
        XCTAssertEqual(ranked([strong, seven]).count, 1, "the lower-ranked one gives way")
    }
}
