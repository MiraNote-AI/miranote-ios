import Foundation

// swiftlint:disable function_parameter_count
/// Which repeat themes rest on a night, and why (spec H1-H3, plus the wait
/// after a failed try). All arithmetic is in whole calendar days, against the
/// slot being planned; the wait after a failed try runs to now instead, so a
/// theme that just failed is not asked again for a night a week out.
enum ThemeCooldown {
    /// Pushes of one theme older than this many days no longer lengthen its rest.
    static let yearDays = 365

    /// Theme id to the reason it cannot be pushed in `slot`; themes not
    /// listed are free. Reasons are for the debug page and never name photos.
    static func blocked(rows: [ThemeRow], ledger: [LedgerEntry], records: [String: ThemePhoto],
                        tries: [String: Date], tuning: RepeatTuning, at slot: Date, now: Date,
                        calendar: Calendar) -> [String: String] {
        let standing = ledger.filter {
            $0.isRepeat && !$0.isDebug && $0.removedAt == nil && $0.removedReason == nil
                && $0.notDeliveredReason == nil && $0.themeId != nil
        }
        let byTheme = Dictionary(grouping: standing) { $0.themeId ?? "" }
        let byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [String: String] = [:]
        for row in rows {
            if let reason = ownReason(row, pushes: byTheme[row.id] ?? [], records: records, tuning: tuning,
                                      at: slot, calendar: calendar)
                ?? siblingReason(row, byTheme: byTheme, byId: byId, tuning: tuning, at: slot, calendar: calendar)
                ?? tryReason(row.id, tries: tries, tuning: tuning, now: now, calendar: calendar) {
                result[row.id] = reason
            }
        }
        return result
    }

    private static func days(from first: Date, to second: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                to: calendar.startOfDay(for: second)).day ?? 0
    }

    private static func ownReason(_ row: ThemeRow, pushes: [LedgerEntry], records: [String: ThemePhoto],
                                  tuning: RepeatTuning, at slot: Date, calendar: Calendar) -> String? {
        guard let last = pushes.max(by: { $0.scheduledFor < $1.scheduledFor }) else { return nil }
        let count = max(1, pushes.filter { days(from: $0.scheduledFor, to: slot, calendar: calendar) < yearDays }.count)
        let wait = tuning.cooldownDays + tuning.stepDays * (count - 1)
        let left = wait - days(from: last.scheduledFor, to: slot, calendar: calendar)
        if left > 0 { return "cooldown: \(left) \(left == 1 ? "day" : "days") left" }
        let fresh = Set(row.members.compactMap { records[$0]?.takenAt }
            .filter { $0 > last.scheduledFor }
            .map { PushPhotoPicker.day($0, calendar: calendar) })
        if fresh.count < RoundTwo.minDays { return "needs \(RoundTwo.minDays) new days (\(fresh.count))" }
        return nil
    }

    private static func siblingReason(_ row: ThemeRow, byTheme: [String: [LedgerEntry]], byId: [String: ThemeRow],
                                      tuning: RepeatTuning, at slot: Date, calendar: Calendar) -> String? {
        for (otherId, pushes) in byTheme.sorted(by: { $0.key < $1.key }) where otherId != row.id {
            guard let other = byId[otherId], sameFamily(row, other) else { continue }
            let near = pushes.contains {
                abs(days(from: slot, to: $0.scheduledFor, calendar: calendar)) < tuning.siblingDays
            }
            if near { return "sibling \(otherId.prefix(8)): \(tuning.siblingDays)-day gap" }
        }
        return nil
    }

    private static func sameFamily(_ first: ThemeRow, _ second: ThemeRow) -> Bool {
        if let parent = first.parentId, parent == second.parentId { return true }
        return first.parentId == second.id || second.parentId == first.id
    }

    private static func tryReason(_ id: String, tries: [String: Date], tuning: RepeatTuning, now: Date,
                                  calendar: Calendar) -> String? {
        guard let tried = tries[id] else { return nil }
        let left = tuning.tryCooldownDays - days(from: tried, to: now, calendar: calendar)
        return left > 0 ? "failed try: \(left) \(left == 1 ? "day" : "days") left" : nil
    }
}

// swiftlint:enable function_parameter_count
