import Foundation

extension PushScheduler {
    /// The repeat plan's numbers for the page; the rotation is walked over
    /// the seven nights as `repeatWalk` does: a night with a repeat push is
    /// the next turn, one with a life push counts, an empty one does not,
    /// and a turn due the night before a repeat push is left to it.
    func repeatPlan(days: [SchedulerSnapshot.Day], active: [LedgerEntry]) -> RepeatPlanSnapshot? {
        guard let engine = deps.themeEngine else { return nil }
        let tuning = deps.tuning.load()
        let rotation = RepeatRotation(ledger: deps.ledger.load(), n: tuning.rotationN)
        var walk = rotation
        var next: String?
        for (index, day) in days.enumerated() {
            let leftToNext = days.indices.contains(index + 1) && days[index + 1].entry?.isRepeat == true
            if day.entry?.isRepeat == true || (walk.isRepeatTurn && !leftToNext) {
                next = day.slotDay
                break
            }
            walk.record(day.entry == nil ? .empty : .life)
        }
        var cooldowns: [String: String] = [:]
        if let first = days.first {
            let rows = engine.deps.themes.load()
            let wanted = Set(rows.flatMap(\.members))
            let photos = engine.deps.photos.loadAll().filter { wanted.contains($0.key) }
            cooldowns = ThemeCooldown.blocked(
                rows: rows, ledger: deps.ledger.load(), records: photos,
                tries: repeatTries(), tuning: tuning, at: first.slot, calendar: deps.calendar())
        }
        return RepeatPlanSnapshot(tuning: tuning, lifeSinceRepeat: rotation.lifeSinceRepeat, nextTurnDay: next,
                                  cooldownDay: days.first?.slotDay, cooldowns: cooldowns)
    }
}
