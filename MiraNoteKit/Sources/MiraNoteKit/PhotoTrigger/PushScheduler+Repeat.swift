import Foundation

/// What the repeat pass decided for one run.
struct RepeatPassResult: Sendable {
    /// The nights a repeat push holds (kept, or scheduled now): the life plan leaves them out.
    var repeatSlots: Set<Date> = []
    /// One entry per repeat-held night and per turn that ran round 2, in night order.
    var log: [ScheduleRun.RepeatNight] = []

    /// Round 2 or the compose could not be reached: nothing more is tried this run.
    var isUnavailable: Bool { log.contains { $0.outcome == .unavailable } }
}

/// The repeat pass of every run (spec J1, J3, I4, I5): it runs before the
/// life plan, assuming every other night gets a life push (decision 6).
extension PushScheduler {
    /// Walks `slots` in order with the rotation recounted from the ledger:
    /// - a night that holds a repeat push keeps it;
    /// - a repeat turn whose life push (if any) is over an hour away runs
    ///   round 2; a pass is pushed there and the life push taken back;
    /// - every other night counts as a life night.
    /// A turn that finds nothing, or cannot reach round 2 or the compose,
    /// leaves the later turns of the run to life (decision 5); the turn
    /// stays owed for the next run. Within `repeatBackoff` of a turn that
    /// could not reach them, no turn runs at all (R14 b): the held nights
    /// are still kept and checked. Nil when this build has no repeat themes.
    func repeatPass(slots: [Date], calendar: Calendar, generation mine: Int) async -> RepeatPassResult? {
        guard let engine = deps.themeEngine else { return nil }
        repeatInFlight = true
        defer { repeatInFlight = false }
        var result = RepeatPassResult()
        let standing = deps.ledger.load().filter { $0.isActive && $0.isRepeat }
        if !standing.isEmpty {
            let assets = await deps.library.existing(Array(Set(standing.flatMap(\.photoIds))).sorted())
            guard stillRunning(mine) else { return result }
            await dropBrokenRepeats(assets: assets)
        }
        let tuning = deps.tuning.load()
        var rotation = RepeatRotation(ledger: deps.ledger.load(), n: tuning.rotationN)
        var context: ThemePushContext?
        var exhausted = repeatHeldBack()
        for slot in slots {
            guard stillRunning(mine) else { return result }
            if let held = await heldRepeat(on: slot, calendar: calendar) {
                result.repeatSlots.insert(slot)
                result.log.append(ScheduleRun.RepeatNight(slotDay: SchedulePlanner.day(slot, calendar: calendar),
                                                          outcome: .kept, themeName: held.themeName))
                rotation.record(.repeatTheme)
                continue
            }
            guard rotation.isRepeatTurn, !exhausted, !lifeLocked(on: slot, calendar: calendar) else {
                rotation.record(.life)
                continue
            }
            let loaded = await repeatContext(&context, engine: engine)
            let turn = await repeatTurn(at: slot, context: loaded, engine: engine, tuning: tuning, generation: mine)
            guard stillRunning(mine) else { return result }
            guard let turn else {
                rotation.record(.life)
                continue
            }
            noteAvailability(turn, generation: mine)
            result.log.append(turn)
            let pushed = turn.outcome == .scheduled
            if pushed { result.repeatSlots.insert(slot) }
            exhausted = !pushed
            rotation.record(pushed ? .repeatTheme : .life)
        }
        return result
    }

    /// After the life walk: the nights left with no life fragment
    /// (`noCandidate`, and no push of any kind that day) get a repeat theme
    /// (spec J2, I4). Each night runs one turn with that night's cooldowns,
    /// never a theme already scheduled (back-to-back is fine, the same theme
    /// is not). A fill that finds nothing or fails leaves the night empty and
    /// the next night tries on; one that cannot reach the backend ends the
    /// pass. Nothing runs when `exhausted` (the repeat pass was unavailable)
    /// or within `repeatBackoff` of an unavailable turn (R14 b).
    /// Returns the log row of each night tried, in night order.
    func fillPass(context: RunContext, exhausted: Bool) async -> [ScheduleRun.RepeatNight] {
        guard !exhausted, !repeatHeldBack(), let engine = deps.themeEngine else { return [] }
        repeatInFlight = true
        defer { repeatInFlight = false }
        let mine = context.generation
        let tuning = deps.tuning.load()
        let calendar = context.calendar
        var loaded: ThemePushContext?
        var nights: [ScheduleRun.RepeatNight] = []
        for day in work.days {
            guard stillRunning(mine) else { return nights }
            guard case .empty("noCandidate") = day.state else { continue }
            let slot = day.plan.slot
            let active = deps.ledger.load().filter(\.isActive)
            guard !active.contains(where: { calendar.isDate($0.scheduledFor, inSameDayAs: slot) }) else { continue }
            let scheduled = Set(active.filter(\.isRepeat).compactMap(\.themeId))
            let base = await repeatContext(&loaded, engine: engine)
            guard let turn = await repeatTurn(at: slot, context: base, engine: engine, tuning: tuning,
                                              generation: mine, excluding: scheduled)
            else { continue }
            noteAvailability(turn, generation: mine)
            nights.append(turn)
            if turn.outcome == .unavailable { break }
        }
        return nights
    }

    /// Puts the repeat pass's log and the fill pass's rows into `run`, in
    /// night order. Returns the nights a repeat push holds, filled ones included.
    func fillNights(_ run: inout ScheduleRun, repeats: RepeatPassResult?, context: RunContext,
                    slots: [Date]) async -> Set<Date> {
        guard let repeats else { return [] }
        let fills = await fillPass(context: context, exhausted: repeats.isUnavailable)
        let filled = Set(fills.filter { $0.outcome == .scheduled }.map(\.slotDay))
        run.repeatNights = (repeats.log + fills).sorted { $0.slotDay < $1.slotDay }
        return repeats.repeatSlots.union(slots.filter {
            filled.contains(SchedulePlanner.day($0, calendar: context.calendar))
        })
    }

    /// Fewest photos of a scheduled repeat push still in the library for it to stay.
    static let repeatKeptPhotos = 5

    /// Takes back each scheduled repeat push that can no longer go out as
    /// planned, before its night is looked at (3b block 4): its theme, or
    /// its big theme, is now blocked or sensitive (`.menuTheme`), or fewer
    /// than five of its photos are among `assets`, those the library can
    /// read now, looked up by id (`.missing`). Under limited access a photo not allowed
    /// counts as missing for the push only: no theme is changed. A push
    /// taken back frees its night, which the pass plans again.
    func dropBrokenRepeats(assets: Set<String>) async {
        guard let engine = deps.themeEngine else { return }
        let refused = Self.refusedThemes(engine.deps.themes.load())
        await removeActive(.menuTheme) { $0.isRepeat && $0.themeId.map(refused.contains) == true }
        await removeActive(.missing) {
            $0.isRepeat && $0.photoIds.filter(assets.contains).count < Self.repeatKeptPhotos
        }
    }

    /// The ids of `rows` whose pushes may not go out: blocked or sensitive,
    /// or a small theme whose big theme is (decision 4).
    static func refusedThemes(_ rows: [ThemeRow]) -> Set<String> {
        let refused = Set(rows.filter { $0.status == .blocked || $0.status == .sensitive }.map(\.id))
        return refused.union(rows.filter { $0.parentId.map(refused.contains) == true }.map(\.id))
    }

    /// The repeat push the night of `slot` holds, if any. One push a
    /// night: with a life push on the same night too (old data), the life
    /// push is taken back -- unless it fires within the hour, then the
    /// repeat push is (and nil is returned).
    private func heldRepeat(on slot: Date, calendar: Calendar) async -> LedgerEntry? {
        let night = deps.ledger.load().filter { $0.isActive && calendar.isDate($0.scheduledFor, inSameDayAs: slot) }
        guard let held = night.first(where: \.isRepeat) else { return nil }
        guard night.contains(where: { !$0.isRepeat }) else { return held }
        if lifeLocked(on: slot, calendar: calendar) {
            await removeActive(.replaced) { $0.pushId == held.pushId }
            return nil
        }
        await removeActive(.replaced) { !$0.isRepeat && calendar.isDate($0.scheduledFor, inSameDayAs: slot) }
        return held
    }

    /// How long no repeat turn runs after one that could not reach round 2
    /// or the compose, or that ended in trouble (R14 b).
    static let repeatBackoff: TimeInterval = 3 * 3600

    /// How many turns in a row may end in trouble for a theme -- its photos
    /// unreadable (still in iCloud; user decision 11-30), or round 2 or the
    /// compose erring on its request (owner decision C, 12-02), in any mix
    /// -- before it rests like a theme that failed. Each one before holds
    /// the turns back (R14 b).
    static let troubledTriesBeforeRest = 3

    /// A repeat or fill turn ended unavailable less than `repeatBackoff`
    /// ago. One stamped later than now (the clock was set back since) holds
    /// nothing back and is cleared, so it cannot hold turns back later.
    func repeatHeldBack() -> Bool {
        guard let since = deps.state.load().repeatUnavailableAt else { return false }
        let elapsed = deps.now().timeIntervalSince(since)
        guard elapsed >= 0 else {
            try? deps.state.update { $0.repeatUnavailableAt = nil }
            return false
        }
        return elapsed < Self.repeatBackoff
    }

    /// When each theme last failed a try (`deps.tries`). One stamped later
    /// than now (the clock was set back since) is stored again at now, once:
    /// the theme rests `tryCooldownDays` from now at most.
    func repeatTries() -> [String: Date] {
        let now = deps.now()
        let tries = deps.tries.load()
        for (id, tried) in tries where tried > now { try? deps.tries.record(id, at: now) }
        return tries.mapValues { min($0, now) }
    }

    /// After a repeat or fill turn: one that ended unavailable holds the
    /// next turns back (`repeatUnavailableAt`); one that scheduled a push
    /// lets them run again. Nothing is written when the run was cleared or
    /// turned off.
    private func noteAvailability(_ turn: ScheduleRun.RepeatNight, generation mine: Int) {
        guard stillRunning(mine) else { return }
        let now = deps.now()
        switch turn.outcome {
        case .unavailable: try? deps.state.update { $0.repeatUnavailableAt = now }
        case .scheduled where deps.state.load().repeatUnavailableAt != nil:
            try? deps.state.update { $0.repeatUnavailableAt = nil }
        default: break
        }
    }

    /// One repeat turn at `slot`: the cooldowns of that night (decision 9),
    /// the ranked candidates (minus `excluding`), round 2, and on a pass the
    /// push. The themes that failed rest (`deps.tries`), one the compose
    /// turned down too (decision 8); a call or compose that could not be
    /// reached cools nothing (decision 7), nor one that could not read the
    /// theme's photos or erred on its request, until the third such ending
    /// in a row (11-30, 12-02). Nil when no theme can be pushed that night
    /// (round 2 is not asked), or when the run was cleared or turned off
    /// meanwhile.
    func repeatTurn(at slot: Date, context base: ThemePushContext, engine: ThemeEngine, tuning: RepeatTuning,
                    generation mine: Int, excluding: Set<String> = []) async -> ScheduleRun.RepeatNight? {
        let context = base.reading(deps.ledger.load())
        let ranked = candidates(at: slot, context: context, tuning: tuning, excluding: excluding, engine: engine)
        guard !ranked.isEmpty else { return nil }
        let calls = CallCount()
        let outcome = await ThemeRoundChain.run(ranked, context: context, engine: engine) {
            guard await self.stillRunning(mine) else { return false }
            calls.add()
            return true
        }
        guard let failed = outcome.failed, rest(failed, generation: mine) else { return nil }
        let day = SchedulePlanner.day(slot, calendar: context.calendar)
        switch outcome {
        case .cancelled: return nil
        case .none(_, let tries, _):
            return ScheduleRun.RepeatNight(slotDay: day, outcome: .owed, tries: tries, calls: calls.value)
        case .unavailable(_, let tries, _):
            return ScheduleRun.RepeatNight(slotDay: day, outcome: .unavailable, tries: tries, calls: calls.value)
        case .unreadable(let row, _, var tries, _), .erred(let row, _, var tries, _):
            guard let rested = troubled(row, tries: &tries, generation: mine) else { return nil }
            return ScheduleRun.RepeatNight(slotDay: day, outcome: rested ? .owed : .unavailable, tries: tries,
                                           calls: calls.value)
        case .passed(let candidate, let photos, let usages, let tries, _):
            let passed = PassedTheme(row: candidate.row, photos: photos, usages: usages, tries: tries,
                                     score: candidate.score, calls: calls.value)
            return await pushNight(passed, slot: slot, context: context, generation: mine)
        }
    }

    /// The themes that can be pushed in `slot`, best first. The pushes that
    /// stand, those scheduled earlier in the run included, hold their
    /// photos and rest their themes and siblings. The run loads the rows
    /// once: a theme blocked, made sensitive or retired since (as read now)
    /// is left out, so a theme blocked during its compose is not asked
    /// about again on a later night of the run.
    private func candidates(at slot: Date, context: ThemePushContext, tuning: RepeatTuning,
                            excluding: Set<String>, engine: ThemeEngine) -> [ThemeCandidate] {
        let standing = context.ledger.filter {
            $0.isRepeat && !$0.isDebug && $0.removedAt == nil && $0.removedReason == nil
                && $0.notDeliveredReason == nil
        }
        let blocked = ThemeCooldown.blocked(rows: context.rows, ledger: context.ledger, records: context.records,
                                            tries: repeatTries(), tuning: tuning, at: slot,
                                            calendar: context.calendar)
        // A photo of a blocked push is never shown again, in a repeat push either (R11).
        let occupied = Set(standing.flatMap(\.photoIds)).union(deps.preferences.load().blockedPhotoIds)
        let rows = engine.deps.themes.load()
        let gone = Self.refusedThemes(rows).union(rows.filter { $0.status == .retired }.map(\.id))
        return ThemeCandidates.ranked(
            rows: context.rows, records: context.records, library: context.library,
            occupied: occupied, excluded: Set(blocked.keys).union(excluding).union(gone),
            everPushed: Set(standing.compactMap(\.themeId)), at: slot, calendar: context.calendar)
    }

    /// `passed` pushed at `slot`, as the night's log says it; nil when
    /// cleared or turned off meanwhile.
    private func pushNight(_ passed: PassedTheme, slot: Date, context: ThemePushContext,
                           generation mine: Int) async -> ScheduleRun.RepeatNight? {
        let name = passed.row.name
        var night = ScheduleRun.RepeatNight(slotDay: SchedulePlanner.day(slot, calendar: context.calendar),
                                            outcome: .owed, themeName: name, tries: passed.tries,
                                            calls: passed.calls ?? 0)
        switch await scheduleRepeat(passed, slot: slot, context: context, generation: mine) {
        case .scheduled:
            night.outcome = .scheduled
            forgetTroubles([passed.row.id])
        case .rejected(let message):
            // Decision 8: turned down by the compose, the theme rests.
            guard rest([passed.row.id], generation: mine) else { return nil }
            night.tries.append("\(name): not written: \(message)")
        case .unavailable(let reason):
            night.outcome = .unavailable
            night.tries.append("\(name): \(reason)")
        case .unreadable(let message), .erred(let message):
            night.tries.append("\(name): \(message)")
            guard let rested = troubled(passed.row, tries: &night.tries, generation: mine) else { return nil }
            if !rested { night.outcome = .unavailable }
        case .notScheduled: night.outcome = .notScheduled
        case .cancelled: return nil
        }
        return night
    }

    /// `context`, loaded the first time a turn needs it: the library rows,
    /// with the records and assets of every row that can be pushed (a
    /// candidate whose members are not loaded would drop out unseen).
    private func repeatContext(_ context: inout ThemePushContext?, engine: ThemeEngine) async -> ThemePushContext {
        if let context { return context }
        let rows = engine.deps.themes.load()
        let loading = rows.filter {
            switch $0.status {
            case .blocked, .sensitive, .retired: return false
            case .active, .frozen: return true
            }
        }
        let loaded = await themePushContext(loading: loading, rows: rows, engine: engine)
        context = loaded
        return loaded
    }

    /// Notes a failed try of each of `ids` (ruling R7); their trouble
    /// counts start over. False, writing nothing, when the run was cleared
    /// or turned off.
    private func rest(_ ids: [String], generation mine: Int) -> Bool {
        guard stillRunning(mine) else { return false }
        let now = deps.now()
        for id in ids { try? deps.tries.record(id, at: now) }
        forgetTroubles(ids)
        return true
    }

    /// Counts a turn that ended in trouble for `row`: its photos
    /// unreadable, or round 2 or the compose erring on its request (its
    /// reason last in `tries`). The `troubledTriesBeforeRest`-th in a row
    /// rests the theme, says why in `tries` and gives true: the turn ends
    /// as the theme's own failure would. Before that, false: a passing
    /// failure. Nil, writing nothing, when the run was cleared or turned off.
    private func troubled(_ row: ThemeRow, tries: inout [String], generation mine: Int) -> Bool? {
        guard stillRunning(mine) else { return nil }
        let count = (deps.state.load().repeatTroubles?[row.id] ?? 0) + 1
        guard count >= Self.troubledTriesBeforeRest else {
            try? deps.state.update { state in
                state.repeatTroubles = (state.repeatTroubles ?? [:]).merging([row.id: count]) { $1 }
            }
            return false
        }
        tries.append("\(row.name): photos unreadable or request erred \(count) times in a row")
        return rest([row.id], generation: mine)
    }

    /// Starts the trouble count of `ids` over (each rested, or was pushed).
    private func forgetTroubles(_ ids: [String]) {
        guard let counts = deps.state.load().repeatTroubles, ids.contains(where: { counts[$0] != nil })
        else { return }
        try? deps.state.update { state in
            let left = (state.repeatTroubles ?? [:]).filter { !ids.contains($0.key) }
            state.repeatTroubles = left.isEmpty ? nil : left
        }
    }

    /// The run of generation `mine` may still write.
    func stillRunning(_ mine: Int) -> Bool {
        mine == generation && !isOff
    }

    /// The night of `slot` has a life push firing within the hour: it stays.
    func lifeLocked(on slot: Date, calendar: Calendar) -> Bool {
        let now = deps.now()
        return deps.ledger.load().contains {
            $0.isActive && !$0.isRepeat && calendar.isDate($0.scheduledFor, inSameDayAs: slot)
                && $0.scheduledFor.timeIntervalSince(now) <= SchedulePlanner.lockWindow
        }
    }
}

/// Counts the round-2 calls one chain makes (`isCurrent` is asked before each).
private final class CallCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    func add() {
        lock.withLock { count += 1 }
    }
}
