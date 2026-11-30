import Foundation

extension PushScheduler {
    /// The repeat plan's numbers for the page; the rotation is walked over
    /// the seven nights as the repeat pass does (a night with a repeat push
    /// resets it, any other counts as life).
    func repeatPlan(days: [SchedulerSnapshot.Day], active: [LedgerEntry]) -> RepeatPlanSnapshot? {
        guard let engine = deps.themeEngine else { return nil }
        let tuning = deps.tuning.load()
        let rotation = RepeatRotation(ledger: deps.ledger.load(), n: tuning.rotationN)
        var walk = rotation
        var next: String?
        for day in days {
            if walk.isRepeatTurn || day.entry?.isRepeat == true {
                next = day.slotDay
                break
            }
            walk.record(.life)
        }
        var cooldowns: [String: String] = [:]
        if let first = days.first {
            let rows = engine.deps.themes.load()
            let wanted = Set(rows.flatMap(\.members))
            let photos = engine.deps.photos.loadAll().filter { wanted.contains($0.key) }
            cooldowns = ThemeCooldown.blocked(
                rows: rows, ledger: deps.ledger.load(), records: photos,
                tries: deps.tries.load(), tuning: tuning, at: first.slot, calendar: deps.calendar())
        }
        return RepeatPlanSnapshot(tuning: tuning, lifeSinceRepeat: rotation.lifeSinceRepeat, nextTurnDay: next,
                                  cooldownDay: days.first?.slotDay, cooldowns: cooldowns)
    }
}
