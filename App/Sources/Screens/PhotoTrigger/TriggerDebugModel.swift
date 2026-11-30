import MiraNoteKit
import SwiftUI
import UIKit

/// What the debug screen shows and does: the scheduler's snapshot,
/// refreshed on appear and after each action, and the page's buttons.
@MainActor
@Observable
final class TriggerDebugModel {
    private(set) var snapshot: SchedulerSnapshot?
    /// A replan is running.
    private(set) var isReplanning = false
    /// The ledger text was just copied.
    private(set) var copied = false
    /// What the page "Themes" shows; nil until read, or in a build that
    /// finds no themes.
    private(set) var themes: ThemeSnapshot?

    private let scheduler: PushScheduler
    private let themeEngine: ThemeEngine?
    private let tuning: RepeatTuningStore?

    init(scheduler: PushScheduler, themeEngine: ThemeEngine? = nil, tuning: RepeatTuningStore? = nil) {
        self.scheduler = scheduler
        self.themeEngine = themeEngine
        self.tuning = tuning
    }

    /// The repeat plan's numbers as stored.
    var currentTuning: RepeatTuning { tuning?.load() ?? .standard }

    /// Writes the numbers; the plan is re-run by `replan` when the page is left.
    func save(tuning value: RepeatTuning) {
        try? tuning?.save(value)
    }

    /// Why a theme cannot be pushed on tonight's first night; nil when it can.
    func cooldown(of themeId: String) -> String? {
        snapshot?.repeatPlan?.cooldowns[themeId]
    }

    /// 1-based position of tonight's first night in the seven; nil when none.
    func night(of day: String?) -> Int? {
        guard let day, let index = snapshot?.days.firstIndex(where: { $0.slotDay == day }) else { return nil }
        return index + 1
    }

    /// False in a build that finds no repeat themes.
    var findsThemes: Bool { themeEngine != nil }

    /// Reads every theme record: on the page's appearance and actions only.
    func refreshThemes() async {
        guard let themeEngine else { return }
        let read = await themeEngine.snapshot()
        if read != themes { themes = read }
    }

    /// Blocks the theme and takes back its scheduled pushes at once, as
    /// "Not this theme" does (`PushScheduler.blockTheme`); the page shows
    /// the block first, then the nights planned again.
    func block(theme id: String) async {
        guard themeEngine != nil else { return }
        let replan = await scheduler.blockTheme(id)
        await refreshThemes()
        await replan?.value
        await refresh()
    }

    func unblock(theme id: String) async {
        await themeEngine?.unblock(id)
        await refreshThemes()
    }

    func refresh() async {
        snapshot = await scheduler.snapshot()
    }

    func replan() async {
        guard !isReplanning else { return }
        isReplanning = true
        await refresh()
        await scheduler.replan()
        isReplanning = false
        await refresh()
    }

    func clearAll() async {
        await scheduler.clearAll()
        copied = false
        await refresh()
    }

    func unblock(day: String) async {
        await scheduler.unblockDay(day)
        await refresh()
    }

    func clearFewer(_ bucket: PushBucket) async {
        await scheduler.clearFewer(bucket)
        await refresh()
    }

    /// Text only: no photo ids, no coordinates, no key.
    func copyLedger() async {
        let entries = await scheduler.ledgerEntries()
        let current = await scheduler.snapshot()
        UIPasteboard.general.string = LedgerText.copy(entries: entries, runs: current.runs, counters: current.counters)
        copied = true
    }
}
