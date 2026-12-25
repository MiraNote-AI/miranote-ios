import MiraNoteKit
import UIKit
import XCTest
@testable import MiraNote

/// Home K's dates and counts (#354), in the language chosen in Settings.
/// Each test restores the simulator's choice.
@MainActor
final class HomeCopyTests: XCTestCase {
    private var before: LanguageChoice!
    private var storedLanguages: Any?

    override func setUpWithError() throws {
        let domain = UserDefaults.standard.persistentDomain(forName: try XCTUnwrap(Bundle.main.bundleIdentifier))
        storedLanguages = domain?["AppleLanguages"]
        before = AppSettings.shared.language
        AppSettings.shared.language = .english
    }

    override func tearDown() {
        AppSettings.shared.language = before
        UserDefaults.standard.set(storedLanguages, forKey: "AppleLanguages")
    }

    /// Tuesday 22 December 2026, at noon where the test runs.
    private let tuesday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
    private let sunday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!

    func testTodayIsTheWeekdayOverTheDayInSmallCaps() {
        XCTAssertEqual(HomeCopy.today(tuesday), "TUESDAY  /  DECEMBER 22")
        XCTAssertEqual(HomeCopy.todaySpoken(tuesday), "Tuesday December 22", "VoiceOver reads no slash")
        AppSettings.shared.language = .simplifiedChinese
        let chinese = HomeCopy.today(tuesday)
        XCTAssertTrue(chinese.hasSuffix("12\u{6708}22\u{65E5}"), chinese)
        XCTAssertFalse(chinese.contains(","), "no English comma in Chinese")
    }

    func testTheLatestCardNamesTheDateAndTheCollection() {
        let page = Memory(title: "Sunday at the lake", memoryDate: sunday)
        let latest = LatestPage(collection: MemoryCollection(title: "Daily Log", memories: [page]), memory: page)
        XCTAssertEqual(HomeCopy.latestMeta(latest), "December 20 \u{00B7} Daily Log")
        XCTAssertEqual(HomeCopy.latestLabel(latest), "Latest memory, Sunday at the lake, December 20, Daily Log")
    }

    func testAnUntitledPageTakesTheFallback() {
        XCTAssertEqual(HomeCopy.title(Memory(title: "  ")), "Untitled")
        XCTAssertEqual(HomeCopy.title(Memory(title: "Golden hour")), "Golden hour")
    }

    func testTileMetaCountsPagesInTheirPluralAndDatesTheNewest() {
        XCTAssertEqual(HomeCopy.tileMeta(pages: 2, newest: sunday), "2 pages \u{00B7} Dec 20")
        XCTAssertEqual(HomeCopy.tileMeta(pages: 1, newest: sunday), "1 page \u{00B7} Dec 20")
        XCTAssertEqual(HomeCopy.tileMeta(pages: 0, newest: nil), "No pages here yet.", "an empty collection")
        AppSettings.shared.language = .simplifiedChinese
        XCTAssertTrue(HomeCopy.tileMeta(pages: 2, newest: sunday).hasPrefix("2 \u{9875}"))
    }

    /// At the largest text size a long word still fits its column whole,
    /// in every theme: a tile's name on the narrowest phone (375 pt: two
    /// tiles of 165.5) and the latest card's title column (155.5).
    func testALongWordFitsItsColumnAtTheLargestTextSize() {
        let scale = AppSettings.shared.textScale
        defer { AppSettings.shared.setTextScale(scale) }
        AppSettings.shared.setTextScale(AppSettings.textScaleRange.upperBound)
        XCTAssertEqual(TextScale.current, 1.25, "the largest size is in effect")
        for choice in AppearanceChoice.allCases {
            let theme = Theme(appearance: choice)
            for (size, width) in [(CGFloat(19), CGFloat(165.5)), (30, 155.5)] {
                let face = theme.homeSerifUIFont(size: size, weight: 600)
                let fitted = face.withSize(HomeCopy.fittedSize("Celebrations", font: face, width: width))
                let word = "Celebrations".size(withAttributes: [.font: fitted]).width
                XCTAssertLessThanOrEqual(word, width + 0.01, "\(choice) at \(size)")
            }
        }
        let face = Theme(appearance: .system).homeSerifUIFont(size: 19, weight: 600)
        XCTAssertEqual(HomeCopy.fittedSize("Daily Log", font: face, width: 165.5), face.pointSize, "a short name keeps its size")
    }
}
