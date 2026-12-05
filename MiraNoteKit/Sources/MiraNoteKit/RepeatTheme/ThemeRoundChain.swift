import Foundation

/// The phone's view for round 2 and the repeat compose: the library rows,
/// the theme records and library assets of the themes being tried, the
/// ledger. Built by `PushScheduler.themePushContext(loading:rows:engine:)`.
struct ThemePushContext: Sendable {
    /// Every library row (for parents, centers and the blocked names).
    let rows: [ThemeRow]
    let records: [String: ThemePhoto]
    let library: [String: LibraryAsset]
    let ledger: [LedgerEntry]
    let now: Date
    let calendar: Calendar
    /// Photo id -> local `yyyy-MM-dd`.
    let days: [String: String]
    /// Photos of repeat pushes that stand (not debug, not taken back):
    /// never shown again (S10 step 1).
    let repeatPushed: Set<String>
    /// Photos of life-fragment pushes that stand: their days go last.
    let lifeFragment: Set<String>

    func parent(of row: ThemeRow) -> ThemeRow? {
        row.parentId.flatMap { id in rows.first { $0.id == id } }
    }

    /// The theme's center; a small theme's is its big theme's. A stored
    /// empty center counts as none.
    func center(of row: ThemeRow) -> [Float] {
        if let own = row.center, !own.isEmpty { return own }
        return parent(of: row)?.center ?? []
    }

    var aesthetics: [String: Double] { records.compactMapValues(\.aesthetics) }

    /// `row`'s members with a record and still in the library, minus the
    /// photos a repeat push showed.
    func available(_ row: ThemeRow) -> [String] {
        row.members.filter { records[$0] != nil && library[$0] != nil && !repeatPushed.contains($0) }
    }
}

extension ThemePushContext {
    /// The days, and the photos of standing pushes, read from `records` and `ledger`.
    init(rows: [ThemeRow], records: [String: ThemePhoto], library: [String: LibraryAsset], ledger: [LedgerEntry],
         now: Date, calendar: Calendar) {
        let standing = ledger.filter { !$0.isDebug && $0.removedAt == nil && $0.removedReason == nil }
        self.init(rows: rows, records: records, library: library, ledger: ledger, now: now, calendar: calendar,
                  days: records.mapValues { PushPhotoPicker.day($0.takenAt, calendar: calendar) },
                  repeatPushed: Set(standing.filter(\.isRepeat).flatMap(\.photoIds)),
                  lifeFragment: Set(standing.filter { !$0.isRepeat }.flatMap(\.photoIds)))
    }

    /// The same photos with the ledger as it is now (a night scheduled
    /// meanwhile).
    func reading(_ ledger: [LedgerEntry]) -> ThemePushContext {
        ThemePushContext(rows: rows, records: records, library: library, ledger: ledger, now: now, calendar: calendar)
    }
}

/// How a round-2 chain ended. `failed` is always the theme ids to cool
/// down: the candidates skipped under 5 days of candidates, found like a
/// listed name, or left under 5 days by round 2 -- never one whose call
/// failed or erred, and never one left untried. `tries` holds one reason each.
enum ChainOutcome: Sendable {
    /// `photos`: those left after round 2. `tries` and `failed`: the
    /// candidates before it that failed.
    case passed(ThemeCandidate, photos: [String], usages: [RoundUsage], tries: [String], failed: [String])
    /// Every candidate tried or ruled out (a turn left owed).
    case none(usages: [RoundUsage], tries: [String], failed: [String])
    /// A call failed for transport or gave no JSON: stop for this run. That
    /// candidate is not cooled down (its reason ends `tries`); `failed`
    /// holds those that failed before it.
    case unavailable(usages: [RoundUsage], tries: [String], failed: [String])
    /// Too few of the row's candidate photos could be read (not downloaded
    /// yet) to span 5 days: stop for this run like `unavailable`, its
    /// reason last in `tries`. The scheduler counts these for the row, in a
    /// row (11-30).
    case unreadable(ThemeRow, usages: [RoundUsage], tries: [String], failed: [String])
    /// The backend or the model erred on the row's request (`Try.erred`):
    /// stop for this run like `unavailable`, its reason last in `tries`.
    /// Not a judgment of the theme: the scheduler counts these for the
    /// row with the unreadable ones (owner decision C, 12-02).
    case erred(ThemeRow, usages: [RoundUsage], tries: [String], failed: [String])
    case cancelled

    /// The theme ids to cool down, however the chain ended; nil when cancelled.
    var failed: [String]? {
        switch self {
        case .passed(_, _, _, _, let failed), .none(_, _, let failed), .unavailable(_, _, let failed),
             .unreadable(_, _, _, let failed), .erred(_, _, _, let failed):
            return failed
        case .cancelled: return nil
        }
    }
}

/// Round 2 over ranked candidates (spec I1-I5), shared by night planning
/// and, one step at a time, by "test-push this theme". A candidate that
/// fails makes way for the next-ranked one, never for its big theme (11-29).
enum ThemeRoundChain {
    /// What one round-2 call gave.
    enum Try: Sendable {
        case passed(photos: [String])
        case similar([RoundTwoAnswer.Similar])
        /// Fewer than 5 days left after the answer on reads not cut by the
        /// budget or a suspension of the app (those end `unreadable` and
        /// `unavailable`).
        case short(String)
        /// The call failed (unreachable, a timeout -- the model's too --, 401,
        /// 429, any other HTTP error) or its answer was not JSON; or a
        /// suspension of the app cut the reads short and too few days were
        /// read, or left after the answer.
        case unavailable(String)
        /// Too few candidate images could be read (not downloaded yet) to
        /// span 5 days: no call made. Or the read budget cut the reads and
        /// the answer on the photos read left under 5 days. Ends the chain
        /// as `unavailable` does, naming the theme.
        case unreadable(String)
        /// The backend refused the theme's request (400: its images) or the
        /// model failed on it for another reason than a timeout (502, billed
        /// or not): an error on that theme's request, not a judgment of it.
        /// Ends the chain as `unavailable` does, naming the theme.
        case erred(String)
    }

    /// Walks `ranked` in order. A candidate under 5 days of round-2
    /// candidates is skipped with no call; one round 2 finds like a listed
    /// name, or leaves under 5 days, makes way for the next. Those three go
    /// into `failed`, each with its reason in `tries`, however the chain
    /// ends. A failed or erred call, or too few images read, ends it
    /// without that candidate in `failed`. At most `maxCalls` calls are
    /// made; `isCurrent` is asked before each.
    static func run(_ ranked: [ThemeCandidate], context: ThemePushContext, engine: ThemeEngine,
                    maxCalls: Int = 3, isCurrent: @Sendable () async -> Bool) async -> ChainOutcome {
        var usages: [RoundUsage] = []
        var tries: [String] = []
        var failed: [String] = []
        var calls = 0
        for candidate in ranked {
            guard calls < maxCalls else { break }
            let row = candidate.row
            let sent = candidates(row, photos: candidate.photos, context: context)
            if let reason = tooFew(row, candidates: sent) {
                tries.append(reason)
                failed.append(row.id)
                continue
            }
            guard await isCurrent() else { return .cancelled }
            calls += 1
            let (outcome, usage) = await themeTry(row, candidates: sent, context: context, engine: engine)
            if let usage { usages.append(usage) }
            switch outcome {
            case .passed(let photos):
                return .passed(candidate, photos: photos, usages: usages, tries: tries, failed: failed)
            case .unavailable(let reason), .unreadable(let reason), .erred(let reason):
                tries.append(reason)
                return stopped(by: outcome, of: row, usages: usages, tries: tries, failed: failed)
            case .similar(let names):
                tries.append("\(row.name): too like \(alike(names))")
                failed.append(row.id)
            case .short(let reason):
                tries.append(reason)
                failed.append(row.id)
            }
        }
        return .none(usages: usages, tries: tries, failed: failed)
    }

    /// How the chain ends when `row`'s call `outcome` failed (its reason
    /// last in `tries`): an unreadable or erred theme is named, any other
    /// failure only stops. None cools `row`.
    private static func stopped(by outcome: Try, of row: ThemeRow, usages: [RoundUsage], tries: [String],
                                failed: [String]) -> ChainOutcome {
        switch outcome {
        case .erred: return .erred(row, usages: usages, tries: tries, failed: failed)
        case .unreadable: return .unreadable(row, usages: usages, tries: tries, failed: failed)
        default: return .unavailable(usages: usages, tries: tries, failed: failed)
        }
    }

    /// A round-2 failure that is an error on the theme's own request: its
    /// images refused (400), or the model failing on them other than by
    /// timing out (an empty reason too).
    static func isThemeError(_ failure: RoundTwoFailure) -> Bool {
        switch failure {
        case .call(.badRequest): return true
        case .call(.model(let reason, _)):
            let said = reason.lowercased()
            return !said.contains("timeout") && !said.contains("timed")
        default: return false
        }
    }

    /// Why round 2 is not asked about `row` with these candidates (one a
    /// day, so under 5 days of photos), or nil.
    static func tooFew(_ row: ThemeRow, candidates: [String]) -> String? {
        candidates.count >= RoundTwo.minDays ? nil : "\(row.name): \(candidates.count) days of photos"
    }

    /// "Scale (same), Sky (much like)": the names round 2 found the theme like.
    static func alike(_ names: [RoundTwoAnswer.Similar]) -> String {
        names.map { "\($0.name) (\($0.level))" }.joined(separator: ", ")
    }

    /// Decision 12 on `photos` (a theme's photos still in the library,
    /// minus those a repeat push showed): one a day, a content theme's by
    /// its evidence, life-fragment days last, at most 15.
    static func candidates(_ row: ThemeRow, photos: [String], context: ThemePushContext) -> [String] {
        var evidence: [String: Float] = [:]
        if case .content(let wanted) = row.rule {
            for id in photos {
                let scores = (context.records[id]?.labels ?? []).filter { wanted.contains($0.id) }.map(\.confidence)
                if let top = scores.max() { evidence[id] = top }
            }
        }
        return PushPhotoPicker.candidates(photos, takenAt: context.records.mapValues(\.takenAt), days: context.days,
                                          aesthetics: context.aesthetics,
                                          vectors: context.records.mapValues(\.vector),
                                          center: context.center(of: row), lifeFragmentPhotos: context.lifeFragment,
                                          evidence: evidence)
    }

    /// Round 2's facts for an occasion row's candidates; big and content rows send none.
    static func photoFacts(_ row: ThemeRow, candidates: [String],
                           context: ThemePushContext) -> [String: RoundTwoRequest.PhotoFacts] {
        guard case .occasion(let keys) = row.rule else { return [:] }
        var facts: [String: RoundTwoRequest.PhotoFacts] = [:]
        for id in candidates {
            guard let record = context.records[id] else { continue }
            let hour = context.calendar.component(.hour, from: record.takenAt)
            let atPlace: Bool?
            if let location = record.location {
                atPlace = keys.contains { key in key.place.map { $0.km(to: location) <= PileSplits.placeKm } ?? false }
            } else {
                atPlace = keys.allSatisfy { $0.place == nil } ? true : nil
            }
            facts[id] = RoundTwoRequest.PhotoFacts(daypart: Daypart(hour: hour).rawValue, hour: hour,
                                                   atPlace: atPlace)
        }
        return facts
    }

    /// One round-2 call on `candidates` (5 days or more of them), compared
    /// with the names `RoundTwo.comparisonLists` gives; what is left of
    /// them; and what the call cost.
    static func themeTry(_ row: ThemeRow, candidates: [String], context: ThemePushContext,
                         engine: ThemeEngine) async -> (Try, RoundUsage?) {
        let lists = RoundTwo.comparisonLists(ledger: context.ledger, rows: context.rows, themeId: row.id,
                                             now: context.now, calendar: context.calendar)
        let call = await engine.roundTwo(
            theme: RoundTwoRequest.Theme(name: row.name, noun: row.noun, samePart: row.samePart),
            candidates: candidates, days: context.days, pushed: lists.pushed, blocked: lists.blocked,
            themeId: row.id, facts: photoFacts(row, candidates: candidates, context: context))
        switch call.result {
        case .failure(let failure):
            let reason = "\(row.name): \(failure.text)"
            if case .unreadableImages = failure { return (.unreadable(reason), call.usage) }
            return (isThemeError(failure) ? .erred(reason) : .unavailable(reason), call.usage)
        case .success(let answer):
            guard answer.similarTo.isEmpty else { return (.similar(answer.similarTo), call.usage) }
            let left = RoundTwo.survivors(answer, candidates: call.numbering, aesthetics: context.aesthetics,
                                          days: context.days)
            guard left.days >= RoundTwo.minDays else {
                // The photos a suspension left unread may be what is missing: nothing to count.
                guard !call.readsSuspended else {
                    let reason = "\(row.name): \(left.days) days left after round 2 on the photos read before "
                        + "the app was suspended"
                    return (.unavailable(reason), call.usage)
                }
                // The photos the budget left unread may be what is missing: not a judgment of the theme.
                guard !call.readsCut else {
                    let reason = "\(row.name): \(left.days) days left after round 2 on the photos read in time"
                    return (.unreadable(reason), call.usage)
                }
                return (.short("\(row.name): \(left.days) days left after round 2"), call.usage)
            }
            return (.passed(photos: left.photos), call.usage)
        }
    }
}
