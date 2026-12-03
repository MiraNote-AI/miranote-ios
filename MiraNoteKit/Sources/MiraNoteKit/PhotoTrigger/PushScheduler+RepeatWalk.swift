import Foundation

/// What the repeat work decided for one run.
struct RepeatPassResult: Sendable {
    /// The nights a repeat push holds (kept, or scheduled now).
    var repeatSlots: Set<Date> = []
    /// One entry per repeat-held night and per turn or fill tried, in night order.
    var log: [ScheduleRun.RepeatNight] = []
}

/// Where the repeat walk stands, night by night.
private struct RepeatWalk {
    var result: RepeatPassResult
    var rotation: RepeatRotation
    /// A turn could not reach round 2 or the compose, or the backoff holds: nothing more runs.
    var stopped: Bool
    /// A due turn ran and pushed nothing: the later turns of the run are life (decision 5).
    var turnsDone = false
}

/// The repeat work of every run (spec J1, J2, J3, I4, I5): the pushes
/// already scheduled are checked before the life plan; the turns and
/// fills run after the life walk, every life compose of the run out
/// already (I3), knowing which nights the life plan left empty (M1).
extension PushScheduler {
    /// The log's reason for a turn left to the next night, which holds or fills a repeat push.
    static let turnLeftToNextNight = "next night takes the turn"

    /// Before the life plan, with no AI call: takes back each scheduled
    /// repeat push that can no longer go out (`dropBrokenRepeats`) and
    /// keeps the rest, one push a night (`heldRepeat`). The life plan
    /// leaves the nights kept out. Nil when this build has no repeat themes.
    func keepRepeats(slots: [Date], calendar: Calendar, generation mine: Int) async -> RepeatPassResult? {
        guard deps.themeEngine != nil else { return nil }
        repeatInFlight = true
        defer { repeatInFlight = false }
        var result = RepeatPassResult()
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
    func runRepeats(_ run: inout ScheduleRun, kept: RepeatPassResult?, context: RunContext,
                    slots: [Date]) async -> Set<Date> {
        guard let kept else { return [] }
        let repeats = await repeatWalk(kept, context: context, slots: slots)
        run.repeatNights = repeats.log.sorted { $0.slotDay < $1.slotDay }
        return repeats.repeatSlots
    }

    /// Walks `slots` once, in order, with the rotation recounted from the ledger:
    /// - a night kept by `keepRepeats` stays a repeat night;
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
    func repeatWalk(_ kept: RepeatPassResult, context: RunContext, slots: [Date]) async -> RepeatPassResult {
        guard let engine = deps.themeEngine else { return kept }
        repeatInFlight = true
        defer { repeatInFlight = false }
        let tuning = deps.tuning.load()
        var walk = RepeatWalk(result: kept, rotation: RepeatRotation(ledger: deps.ledger.load(), n: tuning.rotationN),
                              stopped: repeatHeldBack())
        var loaded: ThemePushContext?
        for index in slots.indices {
            guard stillRunning(context.generation) else { break }
            await walkNight(index, of: slots, walk: &walk, loaded: &loaded, engine: engine, tuning: tuning,
                            context: context)
        }
        return walk.result
    }

    // swiftlint:disable function_parameter_count
    /// One night of `repeatWalk`.
    private func walkNight(_ index: Int, of slots: [Date], walk: inout RepeatWalk, loaded: inout ThemePushContext?,
                           engine: ThemeEngine, tuning: RepeatTuning, context: RunContext) async {
        let slot = slots[index]
        let calendar = context.calendar
        guard !walk.result.repeatSlots.contains(slot) else { return walk.rotation.record(.repeatTheme) }
        let fill = isEmptyLifeNight(slot, calendar: calendar)
        let due = walk.rotation.isRepeatTurn && !walk.turnsDone && !lifeLocked(on: slot, calendar: calendar)
        guard !walk.stopped, due || fill else { return walk.rotation.record(lifeMode(slot, calendar: calendar)) }
        if !fill, slots.indices.contains(index + 1), takesRepeat(slots[index + 1], walk.result, calendar: calendar) {
            walk.result.log.append(ScheduleRun.RepeatNight(slotDay: SchedulePlanner.day(slot, calendar: calendar),
                                                           outcome: .owed, tries: [Self.turnLeftToNextNight]))
            return walk.rotation.record(.life)
        }
        let scheduled = fill ? Set(deps.ledger.load().filter { $0.isActive && $0.isRepeat }.compactMap(\.themeId)) : []
        let base = await repeatContext(&loaded, engine: engine)
        guard let turn = await repeatTurn(at: slot, context: base, engine: engine, tuning: tuning,
                                          generation: context.generation, excluding: scheduled),
              stillRunning(context.generation)
        else { return walk.rotation.record(lifeMode(slot, calendar: calendar)) }
        noteAvailability(turn, generation: context.generation)
        walk.result.log.append(turn)
        guard turn.outcome != .scheduled else {
            walk.result.repeatSlots.insert(slot)
            return walk.rotation.record(.repeatTheme)
        }
        walk.stopped = turn.outcome == .unavailable
        walk.turnsDone = walk.turnsDone || due
        walk.rotation.record(lifeMode(slot, calendar: calendar))
    }
    // swiftlint:enable function_parameter_count

    /// The night of `slot` holds a repeat push already, or will be filled.
    private func takesRepeat(_ slot: Date, _ result: RepeatPassResult, calendar: Calendar) -> Bool {
        result.repeatSlots.contains(slot) || isEmptyLifeNight(slot, calendar: calendar)
    }

    /// The night of `slot` was left by the life walk with no fragment, and
    /// no push of any kind stands that day.
    private func isEmptyLifeNight(_ slot: Date, calendar: Calendar) -> Bool {
        guard let day = work.days.first(where: { $0.plan.slot == slot }), case .empty("noCandidate") = day.state
        else { return false }
        return !deps.ledger.load().contains { $0.isActive && calendar.isDate($0.scheduledFor, inSameDayAs: slot) }
    }

    /// How a night with no repeat push counts: life with a life push on it, else empty.
    private func lifeMode(_ slot: Date, calendar: Calendar) -> NightMode {
        let life = deps.ledger.load().contains {
            $0.isActive && !$0.isRepeat && calendar.isDate($0.scheduledFor, inSameDayAs: slot)
        }
        return life ? .life : .empty
    }
}
