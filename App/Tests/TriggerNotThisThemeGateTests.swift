import MiraNoteKit
import XCTest
@testable import MiraNote

/// Decision 8 for the story's "Not this theme", as `TriggerInstallGateTests`
/// pins it for "Not this day": the theme is blocked and its pushes taken
/// back on any install, but the nights are replanned (photos sent) only
/// where this install may schedule automatically.
@MainActor
final class TriggerNotThisThemeGateTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private var ledger: PushLedgerStore { PushLedgerStore(file: folder.appendingPathComponent("ledger.json")) }
    private var log: ScheduleLogStore { ScheduleLogStore(file: folder.appendingPathComponent("log.json")) }

    /// A controller over the synthetic library, the fake AI and a theme
    /// finder, with the nights planned once and a repeat push of "theme-1"
    /// scheduled among them.
    private func makePlanned() async throws -> (TriggerController, pushId: String) {
        let library = SyntheticTriggerLibrary()
        let records = PushRecordStore(directory: folder.appendingPathComponent("pushes"))
        let folder = self.folder!
        let themes = folder.appendingPathComponent("themes", isDirectory: true)
        let engine = ThemeEngine(ThemeDependencies(
            library: library, analyzer: library, analyses: AnalysisStore(directory: folder.appendingPathComponent("a")),
            photos: ThemePhotoStore(directory: themes.appendingPathComponent("photos")),
            themes: ThemeLibrary(file: themes.appendingPathComponent("library.json")),
            rounds: RoundLog(file: themes.appendingPathComponent("rounds.json")),
            window: ThemeWindowStore(file: themes.appendingPathComponent("window.json")),
            runs: ThemeRunLog(file: themes.appendingPathComponent("runs.json")), client: UITestThemeRoundClient(),
            imageData: { await library.uploadData(for: $0) },
            cooldown: ThemeAskCooldownStore(file: themes.appendingPathComponent("failed-asks.json"))))
        let controller = TriggerController(
            photos: library, records: records,
            dependencies: { flag in
                SchedulerDependencies(
                    library: library, analyzer: library, places: UITestPlaces(), client: UITestComposeClient(),
                    notifications: UITestNotifier(),
                    analyses: AnalysisStore(directory: folder.appendingPathComponent("analysis")),
                    records: records,
                    ledger: PushLedgerStore(file: folder.appendingPathComponent("ledger.json")),
                    preferences: PushPreferencesStore(file: folder.appendingPathComponent("preferences.json")),
                    cache: AIResultCache(file: folder.appendingPathComponent("cache.json")),
                    log: ScheduleLogStore(file: folder.appendingPathComponent("log.json")),
                    state: SchedulerStateStore(file: folder.appendingPathComponent("state.json")),
                    lastRun: LastRunStore(file: folder.appendingPathComponent("last-run.json")),
                    fakeAI: { flag.value }, zh: TriggerContent.zh, themeEngine: engine,
                    tuning: RepeatTuningStore(file: folder.appendingPathComponent("repeat-tuning.json")),
                    tries: ThemeTryStore(file: themes.appendingPathComponent("tries.json")))
            },
            permissions: .none, fakeAI: true, prefetchFonts: {})
        await controller.scheduler.appBecameActive()
        var row = try XCTUnwrap(ledger.load().filter(\.isActive).max { $0.scheduledFor < $1.scheduledFor })
        row.pushId = "repeat-push"
        row.identifier = "pt.repeat-push"
        row.mode = RepeatComposeMeta.mode
        row.themeId = "theme-1"
        try ledger.save(ledger.load() + [row])
        return (controller, row.pushId)
    }

    func testNotThisThemeBeforeTheGatesResolveTakesBackButDoesNotReplan() async throws {
        let (controller, pushId) = try await makePlanned()
        let runs = log.runs().count
        let blocking = await controller.blockTheme(ofPush: pushId)
        XCTAssertNotNil(blocking, "the push names a theme")
        await blocking?.value
        let entry = try XCTUnwrap(ledger.load().first { $0.pushId == pushId })
        XCTAssertEqual(entry.menuAction, .notThisTheme, "the ledger is stamped")
        XCTAssertEqual(entry.removedReason, .menuTheme, "its push is taken back")
        XCTAssertEqual(log.runs().count, runs, "unknown install: fail closed, nothing reaches the backend")
    }

    func testNotThisThemeOnAClosedInstallDoesNotReplan() async throws {
        let (controller, pushId) = try await makePlanned()
        _ = await controller.resolveGates { .closed }
        let runs = log.runs().count
        await controller.blockTheme(ofPush: pushId)?.value
        XCTAssertEqual(ledger.load().first { $0.pushId == pushId }?.removedReason, .menuTheme)
        XCTAssertEqual(log.runs().count, runs, "no run")
    }

    func testNotThisThemeOnAnOpenInstallReplans() async throws {
        let (controller, pushId) = try await makePlanned()
        _ = await controller.resolveGates { InstallSource.Gates(showsDebugEntry: true, schedulesAutomatically: true) }
        let runs = log.runs().count
        await controller.blockTheme(ofPush: pushId)?.value
        XCTAssertEqual(ledger.load().first { $0.pushId == pushId }?.removedReason, .menuTheme)
        XCTAssertEqual(log.runs().count, runs + 1, "the nights are planned again")
        XCTAssertEqual(log.runs().first?.trigger, "replan", "newest first")
    }
}
