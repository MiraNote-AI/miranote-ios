import Foundation

/// Why "test-push this theme" stopped without a push. `text` is English,
/// for the debug page.
public enum ThemePushStop: Equatable, Sendable {
    /// This build finds no repeat themes (no `themeEngine`).
    case notSetUp
    /// No theme has that id (any more).
    case unknownTheme
    case sensitive
    case blocked
    /// The theme has no name to send.
    case unnamed
    /// Too few days of photos, of candidates or left after round 2. A
    /// small theme is never swapped for its big theme (11-29).
    case notEnoughDays(String)
    /// Round 2 found it the same as, or much like, these listed themes.
    case similar([RoundTwoAnswer.Similar])
    /// Every round-2 try failed, for these reasons.
    case triesUsedUp([String])
    /// The repeat compose turned it down, with the backend's message.
    case composeRejected(String)

    public var text: String {
        switch self {
        case .notSetUp: return "Repeat themes are not set up in this build"
        case .unknownTheme: return "The theme is no longer in the library"
        case .sensitive: return "The theme is sensitive"
        case .blocked: return "The theme is blocked"
        case .unnamed: return "The theme has no name"
        case .notEnoughDays(let reason): return reason
        case .similar(let names):
            return "Too like " + ThemeRoundChain.alike(names)
        case .triesUsedUp(let reasons):
            return "\(reasons.count) round 2 tries did not pass: " + reasons.joined(separator: "; ")
        case .composeRejected(let message): return "Not written: \(message)"
        }
    }
}

/// What a repeat theme's push adds to its record and ledger row.
struct RepeatPushInfo: Sendable {
    let themeId: String
    let themeName: String
    let roundUsages: [RoundUsage]
    let roundTwoTries: [String]
    /// How the theme scored when picked; nil for a test push.
    var themeScore: ThemeScore?
    /// Round-2 calls the pick used; nil for a test push.
    var roundTwoCalls: Int?
}

extension LedgerEntry {
    /// Marks the row a repeat theme's push.
    mutating func mark(_ theme: RepeatPushInfo) {
        mode = RepeatComposeMeta.mode
        themeId = theme.themeId
        themeName = theme.themeName
        roundUsages = theme.roundUsages
        roundTwoTries = theme.roundTwoTries
        themeScore = theme.themeScore
        roundTwoCalls = theme.roundTwoCalls
    }
}

/// "Test-push this theme" (spec 6.10, F2, 6.13): round 2 on the theme's
/// candidates, the photos picked, the repeat compose, pushed in 10 s as a
/// debug push. It never counts as pushed and never touches the plan.
extension PushScheduler {
    /// Round-2 tries one test push makes at most (F2).
    static let maxThemeTries = 3

    /// One press, as progress. A sensitive or blocked theme is refused
    /// with the reason and nothing is sent. A second press while one runs
    /// is ignored (its stream ends at once), as is any press turned off.
    public func tryTheme(_ themeId: String) -> AsyncStream<TriggerProgress> {
        let (stream, continuation) = AsyncStream<TriggerProgress>.makeStream()
        guard !themePressing, !isOff else {
            continuation.finish()
            return stream
        }
        themePressing = true
        let mine = generation
        themePress = Task { await self.pressTheme(themeId, generation: mine, out: continuation) }
        return stream
    }

    private func pressTheme(_ themeId: String, generation mine: Int,
                            out: AsyncStream<TriggerProgress>.Continuation) async {
        defer {
            themePressing = false
            themePress = nil
            out.finish()
        }
        out.yield(.preparing)
        guard await deps.notifications.requestPermission() else { return out.step(.failed(.notificationsOff)) }
        let access = await deps.library.requestAccess()
        guard access != .denied else { return out.step(.failed(.photosDenied)) }
        if access == .limited { out.yield(.partialLibrary) }
        guard let engine = deps.themeEngine else { return out.step(.themeStopped(.notSetUp)) }
        let rows = await engine.snapshot().themes
        guard let row = rows.first(where: { $0.id == themeId }) else {
            return out.step(.themeStopped(.unknownTheme))
        }
        if let refusal = Self.refusal(row) { return out.step(.themeStopped(refusal)) }
        let context = await themePushContext(loading: [row], rows: rows, engine: engine)
        switch await checkRoundTwo(row, context: context, engine: engine, generation: mine, out: out) {
        case .stopped(let stop): out.yield(.themeStopped(stop))
        case .cancelled: return
        case .passed(let passed): await composeTheme(passed, context: context, generation: mine, out: out)
        }
    }

    /// Why `row` is not pushed whatever its photos, or nil.
    static func refusal(_ row: ThemeRow) -> ThemePushStop? {
        switch row.status {
        case .sensitive: return .sensitive
        case .blocked: return .blocked
        default: break
        }
        return row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .unnamed : nil
    }

    // MARK: What a push reads

    /// The phone's view for repeat pushes of the rows in `loading`: their
    /// theme records and library assets, every row of `rows` (the library)
    /// for parents and the blocked names, the ledger.
    func themePushContext(loading: [ThemeRow], rows: [ThemeRow], engine: ThemeEngine) async -> ThemePushContext {
        let now = deps.now()
        let calendar = deps.calendar()
        let wanted = Set(loading.flatMap(\.members))
        let records = engine.deps.photos.loadAll().filter { wanted.contains($0.key) }
        let since = records.values.map(\.takenAt).min() ?? now
        let known = deps.analyses.loadAll().compactMapValues(\.originalFilename)
        let assets = await deps.library.assets(since: since, knownFilenames: known).filter { wanted.contains($0.id) }
        return ThemePushContext(
            rows: rows, records: records,
            library: Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            ledger: deps.ledger.load(), now: now, calendar: calendar)
    }

    // MARK: Round 2

    struct PassedTheme {
        /// The theme pressed, or picked for the night.
        let row: ThemeRow
        let photos: [String]
        let usages: [RoundUsage]
        /// Why the tries before failed.
        let tries: [String]
        /// A night's pick only: how it scored and the round-2 calls it used.
        var score: ThemeScore?
        var calls: Int?

        var info: RepeatPushInfo {
            RepeatPushInfo(themeId: row.id, themeName: row.name, roundUsages: usages, roundTwoTries: tries,
                           themeScore: score, roundTwoCalls: calls)
        }
    }

    enum ThemeCheck {
        case passed(PassedTheme)
        case stopped(ThemePushStop)
        /// Turned off or cleared meanwhile: nothing more is said.
        case cancelled
    }

    /// Up to three round-2 tries of the pressed theme only (F2): a failed
    /// call or an answer that is not JSON is tried again; under 5 days of
    /// candidates (no call) or of photos left after the answer, or a listed
    /// name it is like, stops at once. It never switches to the big theme
    /// (11-29): it says why the pressed one failed.
    private func checkRoundTwo(_ row: ThemeRow, context: ThemePushContext, engine: ThemeEngine, generation mine: Int,
                               out: AsyncStream<TriggerProgress>.Continuation) async -> ThemeCheck {
        let candidates = ThemeRoundChain.candidates(row, photos: context.available(row), context: context)
        if let reason = ThemeRoundChain.tooFew(row, candidates: candidates) {
            return .stopped(.notEnoughDays(reason))
        }
        var tries: [String] = []
        var usages: [RoundUsage] = []
        for attempt in 1...Self.maxThemeTries {
            guard mine == generation, !isOff, !Task.isCancelled else { return .cancelled }
            out.yield(.checkingTheme(attempt: attempt, theme: row.name, candidates: candidates.count))
            let (outcome, usage) = await ThemeRoundChain.themeTry(row, candidates: candidates, context: context,
                                                                  engine: engine)
            if let usage { usages.append(usage) }
            switch outcome {
            case .passed(let photos):
                return .passed(PassedTheme(row: row, photos: photos, usages: usages, tries: tries))
            case .similar(let names): return .stopped(.similar(names))
            case .short(let reason): return .stopped(.notEnoughDays(reason))
            case .unavailable(let reason), .unreadable(let reason), .erred(let reason):
                tries.append(reason)
                if attempt < Self.maxThemeTries { out.yield(.themeTryFailed(attempt: attempt, reason: reason)) }
            }
        }
        return .stopped(.triesUsedUp(tries))
    }

    // MARK: Compose and push

    /// The photos picked (decision 13), the repeat compose (or, with the
    /// fake AI, the memory made on the phone), the debug push.
    private func composeTheme(_ passed: PassedTheme, context: ThemePushContext, generation mine: Int,
                              out: AsyncStream<TriggerProgress>.Continuation) async {
        let row = passed.row
        let nearby = QuestionPicker.nearbyTypes(context.ledger, around: context.now, calendar: context.calendar)
        let built = repeatMeta(passed, context: context, nearby: nearby)
        out.yield(.composingTheme(theme: row.name, photos: built.meta.photos.count))
        let composed: ComposeSession.Composed
        switch await composeRepeat(built, context: context) {
        case .success(let value): composed = value
        case .failure(let box):
            switch box.attempt {
            case .rejected(let message): return out.step(.themeStopped(.composeRejected(message)))
            case .stop(let failure): return out.step(.failed(failure))
            case .pushed: return
            }
        }
        guard mine == generation, !isOff else { return }
        let shown = Self.shown(composed.photoIds)
        switch await pushDebug(memory: QuestionPicker.picking(composed.memory, nearby: nearby).memory,
                               photoIds: composed.photoIds, rank: 1, score: Self.themeScore, bucket: .other,
                               belongsTo: shown.last.flatMap { context.days[$0] } ?? "",
                               groupKey: built.meta.groupKey, groupPhotos: shown, place: nil, generation: mine,
                               theme: passed.info) {
        case .pushed: out.yield(.scheduled(rank: 1, score: 0))
        case .refused: out.yield(.failed(.notificationsOff))
        case .cleared: return
        }
    }

    /// The photos picked for `passed` (decision 13) and their repeat meta.
    func repeatMeta(_ passed: PassedTheme, context: ThemePushContext,
                    nearby: [String]) -> (meta: RepeatComposeMeta, photoIds: [String: String]) {
        let picked = PushPhotoPicker.pick(passed.photos, vectors: context.records.mapValues(\.vector),
                                          takenAt: context.records.mapValues(\.takenAt),
                                          center: context.center(of: passed.row))
        return RepeatComposeMeta.build(theme: passed.row, photoIds: picked, photos: context.records,
                                       library: context.library, recentQuestionTypes: nearby,
                                       calendar: context.calendar)
    }

    /// The repeat compose of `built`, or with the fake AI the memory made on the phone.
    func composeRepeat(_ built: (meta: RepeatComposeMeta, photoIds: [String: String]),
                       context: ThemePushContext) async -> Result<ComposeSession.Composed, TriggerAttemptBox> {
        guard !deps.fakeAI() else {
            let aesthetics = built.photoIds.compactMapValues { context.records[$0]?.aesthetics }
            let memory = FakeRepeatMemory.build(meta: built.meta, aesthetics: aesthetics, calendar: context.calendar,
                                                zh: deps.zh)
            return .success(ComposeSession.Composed(memory: memory, photoIds: built.photoIds))
        }
        let session = ComposeSession(library: deps.library, client: deps.client, sleep: deps.sleep, now: deps.now)
        return await session.run(built.meta, photoIds: built.photoIds)
    }

    /// The photos sent, P1... (by date): a repeat push belongs to the last one's day.
    static func shown(_ photoIds: [String: String]) -> [String] {
        (0..<photoIds.count).compactMap { photoIds["P\($0 + 1)"] }
    }

    /// A theme push has no life-fragment score: every part 0, bucket other.
    static let themeScore = FragmentScore(r: 0, s: 0, p: 0, n: 0, u: 0, a: 0, base: 0, multiplier: 1, bucket: .other,
                                          total: 0, days: 0, pushable: true)
}
