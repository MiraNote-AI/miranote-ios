import Foundation

/// What the repeat work decided for one run.
struct RepeatWalkResult: Sendable {
    /// The nights a repeat push holds (kept, or scheduled now).
    var repeatSlots: Set<Date> = []
    /// One entry per repeat-held night and per turn or fill tried, in night order.
    var log: [ScheduleRun.RepeatNight] = []
}

/// Where the repeat walk stands, night by night.
private struct RepeatWalk {
    var result: RepeatWalkResult
    var rotation: RepeatRotation
    /// A turn could not reach round 2 or the compose, or the backoff holds: nothing more runs.
    var stopped: Bool
    /// A due turn ran and pushed nothing: the later turns of the run are life (decision 5).
    var turnsDone = false
    /// The groups of the life pushes turns took back in this walk, in that order.
    var takenBack: [String] = []
    /// The row of a turn left to the night being walked: logged once that night takes a repeat push.
    var deferred: ScheduleRun.RepeatNight?
}

/// The repeat work of every run (spec J1, J2, J3, I4, I5): the pushes
/// already scheduled are checked before the life plan; the turns and
/// fills run after the life walk, every life compose of the run out
/// already (I3), knowing which nights the life plan left empty (M1).
extension PushScheduler {
    /// The log's reason for a turn left to the next night, which holds or fills a repeat push.
    static let turnLeftToNextNight = "next night takes the turn"
    /// The run log's message on the life group a repeat turn took the night of.
    static let takenByRepeat = "taken by a repeat push"

    /// Before the life plan, with no AI call: takes back each scheduled
    /// repeat push that can no longer go out (`dropBrokenRepeats`) and
    /// keeps the rest, one push a night (`heldRepeat`). The life plan
    /// leaves the nights kept out. Nil when this build has no repeat themes.
    func keepRepeats(slots: [Date], calendar: Calendar, generation mine: Int) async -> RepeatWalkResult? {
        guard deps.themeEngine != nil else { return nil }
        repeatInFlight = true
        defer { repeatInFlight = false }
        var result = RepeatWalkResult()
        let standing = deps.ledger.load().filter { $0.isActive && $0.isRepeat }
        if !standing.isEmpty {
            let assets = await deps.library.existing(Array(Set(standing.flatMap(\.photoIds))).sorted())
            guard stillRunning(mine) else { return result }
            await dropBrokenRepeats(assets: assets)
        }
        for slot in slots {
            guard stillRunning(mine) else { return result }
            guard let held = await heldRepeat(on: slot, calendar: calendar) else { continue }
            result.repeatSlots.insert(slot)
            result.log.append(ScheduleRun.RepeatNight(slotDay: SchedulePlanner.day(slot, calendar: calendar),
                                                      outcome: .kept, themeName: held.themeName))
        }
        return result
    }

    /// After the life walk: `repeatWalk`, its log put into `run` in night
    /// order. Returns the nights a repeat push holds; none without `kept`
    /// (no repeat themes in this build).
    func runRepeats(_ run: inout ScheduleRun, kept: RepeatWalkResult?, context: RunContext,
                    slots: [Date]) async -> Set<Date> {
        guard let kept else { return [] }
        let repeats = await repeatWalk(kept, context: context, slots: slots)
        run.repeatNights = repeats.log.sorted { $0.slotDay < $1.slotDay }
        return repeats.repeatSlots
    }

    /// Walks `slots` once, in order, with the rotation recounted from the ledger:
    /// - a night kept by `keepRepeats` stays a repeat night;
    /// - a night with no push takes first a life fragment a turn took back
    ///   earlier in the walk, on its stored answer (no compose);
    /// - a repeat turn whose life push (if any) is over an hour away runs
    ///   round 2; a pass is pushed there and the life push taken back;
    /// - a night the life plan left with no fragment (`noCandidate`, and no
    ///   push of any kind that day) is filled: one turn with that night's
    ///   cooldowns, never a theme already scheduled (spec J2, I4).
    /// A repeat push, kept or new, restarts the count; a life push counts;
    /// an empty night does not. A turn due on a life night whose next night
    /// holds or fills a repeat push is left to that night, so two repeat
    /// nights in a row are both empty nights. A turn that finds nothing
    /// leaves the later turns of the run to life (decision 5), the turn
    /// owed for the next run; a fill that finds nothing leaves its night
    /// empty and the next night tries on. One that cannot reach round 2 or
    /// the compose ends both. Within `repeatBackoff` of such a turn nothing
    /// runs (R14 b). The night of a turn that did not push keeps the life
    /// push the life walk gave it.
    func repeatWalk(_ kept: RepeatWalkResult, context: RunContext, slots: [Date]) async -> RepeatWalkResult {
        guard let engine = deps.themeEngine else { return kept }
        repeatInFlight = true
        defer { repeatInFlight = false }
        let tuning = deps.tuning.load()
        // A push still to come before the first night's day (tonight's, inside the lead time) counts
        // too; one on that day, even before its slot (a zone change), is the walk's to count.
        let firstDay = slots.first.map { context.calendar.startOfDay(for: $0) }
        let rotation = RepeatRotation(ledger: deps.ledger.load(), n: tuning.rotationN, pendingBefore: firstDay)
        var walk = RepeatWalk(result: kept, rotation: rotation, stopped: repeatHeldBack())
        var loaded: ThemePushContext?
        for index in slots.indices {
            guard stillRunning(context.generation) else { break }
            let deferred = walk.deferred
            walk.deferred = nil
            await walkNight(index, of: slots, walk: &walk, loaded: &loaded, engine: engine, tuning: tuning,
                            context: context)
            if let deferred, walk.result.repeatSlots.contains(slots[index]) { walk.result.log.append(deferred) }
        }
        return walk.result
    }

    // swiftlint:disable function_parameter_count
    /// One night of `repeatWalk`.
    private func walkNight(_ index: Int, of slots: [Date], walk: inout RepeatWalk, loaded: inout ThemePushContext?,
                           engine: ThemeEngine, tuning: RepeatTuning, context: RunContext) async {
        let slot = slots[index]
        let calendar = context.calendar
        if walk.result.repeatSlots.contains(slot) {
            walk.rotation.record(.repeatTheme)
            return
        }
        let ledger = deps.ledger.load()
        if await placeTakenBack(at: slot, walk: &walk, ledger: ledger, context: context) {
            walk.rotation.record(.life)
            return
        }
        let fill = isEmptyLifeNight(slot, ledger: ledger, calendar: calendar)
        let due = walk.rotation.isRepeatTurn && !walk.turnsDone && !lifeLocked(on: slot, calendar: calendar)
        guard !walk.stopped, due || fill else {
            walk.rotation.record(lifeMode(slot, ledger: ledger, calendar: calendar))
            return
        }
        if !fill, slots.indices.contains(index + 1),
           takesRepeat(slots[index + 1], walk: walk, ledger: ledger, context: context) {
            walk.deferred = ScheduleRun.RepeatNight(slotDay: SchedulePlanner.day(slot, calendar: calendar),
                                                    outcome: .owed, tries: [Self.turnLeftToNextNight])
            walk.rotation.record(.life)
            return
        }
        let base = await repeatContext(&loaded, engine: engine)
        await runTurn(at: slot, due: due, fill: fill, ledger: ledger, walk: &walk, base: base, engine: engine,
                      tuning: tuning, context: context)
    }

    /// The turn or fill of the night of `slot`, read before it in `ledger`.
    private func runTurn(at slot: Date, due: Bool, fill: Bool, ledger: [LedgerEntry], walk: inout RepeatWalk,
                         base: ThemePushContext, engine: ThemeEngine, tuning: RepeatTuning,
                         context: RunContext) async {
        let calendar = context.calendar
        let scheduled = fill ? Set(ledger.filter { $0.isActive && $0.isRepeat }.compactMap(\.themeId)) : []
        let life = ledger.first { $0.isActive && !$0.isRepeat && calendar.isDate($0.scheduledFor, inSameDayAs: slot) }
        guard let turn = await repeatTurn(at: slot, context: base, engine: engine, tuning: tuning,
                                          generation: context.generation, excluding: scheduled),
              stillRunning(context.generation)
        else {
            walk.rotation.record(lifeMode(slot, ledger: deps.ledger.load(), calendar: calendar))
            return
        }
        noteAvailability(turn, generation: context.generation)
        walk.result.log.append(turn)
        guard turn.outcome != .scheduled else {
            walk.result.repeatSlots.insert(slot)
            walk.rotation.record(.repeatTheme)
            if let life {
                walk.takenBack.append(life.groupKey)
                markTakenBack(life.groupKey, on: SchedulePlanner.day(slot, calendar: calendar))
            }
            return
        }
        walk.stopped = turn.outcome == .unavailable
        walk.turnsDone = walk.turnsDone || due
        walk.rotation.record(lifeMode(slot, ledger: deps.ledger.load(), calendar: calendar))
    }
    // swiftlint:enable function_parameter_count

    /// Schedules on the night of `slot`, which has no push, a life fragment
    /// a turn took back earlier in the walk, on its stored answer (I-1).
    /// True when one was scheduled.
    private func placeTakenBack(at slot: Date, walk: inout RepeatWalk, ledger: [LedgerEntry],
                                context: RunContext) async -> Bool {
        guard !walk.takenBack.isEmpty, let index = work.days.firstIndex(where: { $0.plan.slot == slot }),
              !ledger.contains(where: { $0.isActive && context.calendar.isDate($0.scheduledFor, inSameDayAs: slot) }),
              let pick = takenBackPick(at: slot, groups: walk.takenBack, ledger: ledger, context: context),
              case .ok(let memory, let photoIds) = work.verdicts[pick.cacheKey]
        else { return false }
        log(index, pick, .cachedOk, since: deps.now())
        let place = await placeName(pick.fragment)
        await schedule(index, pick, memory: memory, photoIds: photoIds, place: place, context: context)
        guard case .scheduled = work.days[index].state else { return false }
        walk.takenBack.removeAll { $0 == pick.groupKey }
        return true
    }

    /// The best of `groups` that may go out on the night of `slot` and has
    /// a stored answer, its group and belongs-to day held by no standing
    /// life push; nil when none.
    private func takenBackPick(at slot: Date, groups: [String], ledger: [LedgerEntry],
                               context: RunContext) -> PushCandidate? {
        let ranking = context.ranking
        let fragments = ranking.fragments.filter { groups.contains(ComposeMeta.groupKey($0)) }
        guard !fragments.isEmpty else { return nil }
        let held = ledger.filter { $0.isActive && !$0.isRepeat }
        let verdicts = work.verdicts
        let ranked = PushCandidates.ranked(
            fragments, aiPhotoIds: { (context.picks[ComposeMeta.groupKey($0)] ?? []).map(\.id) }, at: slot,
            analyses: ranking.analyses, library: ranking.library, calendar: context.calendar,
            pastLocations: ranking.pastLocations, pushedDays: context.pushedDays, pushedPhotos: context.pushedPhotos,
            preferences: context.preferences, cache: { verdicts[$0] })
        return ranked.first { candidate in
            guard case .ok = verdicts[candidate.cacheKey] else { return false }
            return !held.contains { $0.groupKey == candidate.groupKey || $0.belongsTo == candidate.belongsTo }
        }
    }

    /// The run log's groups: the life push of `groupKey` on `slotDay`, taken back by a turn, says so.
    private func markTakenBack(_ groupKey: String, on slotDay: String) {
        for index in work.outcomes.indices {
            let outcome = work.outcomes[index]
            guard outcome.slotDay == slotDay, outcome.groupKey == groupKey,
                  outcome.outcome == .ok || outcome.outcome == .cachedOk else { continue }
            work.outcomes[index].message = Self.takenByRepeat
        }
    }

    /// The night of `slot` holds a repeat push already, or will be filled:
    /// left with no fragment and none a turn took back fits it.
    private func takesRepeat(_ slot: Date, walk: RepeatWalk, ledger: [LedgerEntry], context: RunContext) -> Bool {
        if walk.result.repeatSlots.contains(slot) { return true }
        guard isEmptyLifeNight(slot, ledger: ledger, calendar: context.calendar) else { return false }
        return walk.takenBack.isEmpty
            || takenBackPick(at: slot, groups: walk.takenBack, ledger: ledger, context: context) == nil
    }

    /// The night of `slot` was left by the life walk with no fragment, and
    /// no push of any kind stands that day in `ledger`.
    private func isEmptyLifeNight(_ slot: Date, ledger: [LedgerEntry], calendar: Calendar) -> Bool {
        guard let day = work.days.first(where: { $0.plan.slot == slot }), case .empty("noCandidate") = day.state
        else { return false }
        return !ledger.contains { $0.isActive && calendar.isDate($0.scheduledFor, inSameDayAs: slot) }
    }

    /// How a night with no repeat push counts: life with a life push on it in `ledger`, else empty.
    private func lifeMode(_ slot: Date, ledger: [LedgerEntry], calendar: Calendar) -> NightMode {
        let life = ledger.contains {
            $0.isActive && !$0.isRepeat && calendar.isDate($0.scheduledFor, inSameDayAs: slot)
        }
        return life ? .life : .empty
    }
}
