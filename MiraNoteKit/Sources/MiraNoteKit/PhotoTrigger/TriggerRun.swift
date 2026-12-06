import Foundation

/// One press of the debug entry, from the library to a scheduled push
/// (handoff 4 and 7.5): read and analyse the photos, group, score, then
/// try the ranked groups -- at most three per press -- until one comes
/// back from the AI; save it, schedule its push.
///
/// "Push in 10 s" always starts at rank 1; "push next" one after the last
/// rank pushed (or, after three failures, after the last rank tried),
/// back to 1 past the end. The cursor lives as long as this object: a
/// relaunch starts again at 1.
public actor TriggerRun {
    public static let maxTries = 3

    private let deps: TriggerDependencies
    private var cursor: Int?
    public private(set) var isRunning = false
    /// Every progress step so far (tests, debug).
    public private(set) var history: [TriggerProgress] = []
    private var listeners: [AsyncStream<TriggerProgress>.Continuation] = []

    public init(_ dependencies: TriggerDependencies) {
        deps = dependencies
    }

    /// Progress from now on.
    public func progress() -> AsyncStream<TriggerProgress> {
        let (stream, continuation) = AsyncStream<TriggerProgress>.makeStream()
        listeners.append(continuation)
        return stream
    }

    /// "Push in 10 s": from rank 1.
    public func pushTop() async {
        await press(next: false)
    }

    /// "Push the next group".
    public func pushNext() async {
        await press(next: true)
    }

    private func report(_ step: TriggerProgress) {
        history.append(step)
        for listener in listeners { listener.yield(step) }
    }

    private func press(next: Bool) async {
        // A second press while one runs is ignored: no second job.
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        report(.preparing)
        guard await deps.notifier.requestPermission() else { return report(.failed(.notificationsOff)) }
        let access = await deps.library.requestAccess()
        guard access != .denied else { return report(.failed(.photosDenied)) }
        if access == .limited { report(.partialLibrary) }

        let ranking = await TriggerRanking.make(deps) { step in self.report(step) }
        guard !ranking.groups.isEmpty else { return report(.failed(.noFragment)) }
        await tryGroups(ranking, from: next ? (cursor ?? 1) : 1)
    }

    /// Up to three groups from `start`, wrapping past the last.
    private func tryGroups(_ ranking: TriggerRanking, from start: Int) async {
        let count = ranking.groups.count
        var rank = start
        if rank > count {
            rank = 1
            report(.wrapped)
        }
        let tries = min(Self.maxTries, count)
        for attempt in 0..<tries {
            switch await attemptGroup(ranking.groups[rank - 1], ranking: ranking) {
            case .pushed:
                cursor = rank + 1
                return
            case .stop(let failure):
                return report(.failed(failure))
            case .rejected(let message):
                let following = rank < count ? rank + 1 : 1
                guard attempt < tries - 1 else {
                    cursor = following
                    return report(.allFailed(tried: tries))
                }
                report(.rejected(rank: rank, message: message, next: following))
                if following == 1 { report(.wrapped) }
                rank = following
            }
        }
    }

    private func attemptGroup(_ group: RankedGroup, ranking: TriggerRanking) async -> TriggerAttempt {
        let calendar = deps.calendar
        var place: String?
        // A press is never cached: a failed lookup just goes without a place.
        if let center = group.fragment.center { place = (try? await deps.places.name(for: center)) ?? nil }
        report(.askingAI(rank: group.rank, date: TriggerWords.shortDate(group.fragment.belongsTo), place: place,
                         count: group.fragment.uniqueCount))
        let picks = ranking.preselect(group.fragment)
        let built = ComposeMeta.build(fragment: group.fragment, picks: picks, analyses: ranking.analyses,
                                      library: ranking.library, place: place,
                                      bucket: group.score.bucket,
                                      // A press outside the nights: none around it.
                                      recentQuestionTypes: [], calendar: calendar)
        let memory: TriggerMemory
        var photoIds = built.photoIds
        if deps.fakeAI() {
            memory = FakeAIMemory.build(meta: built.meta, photoIds: built.photoIds, picks: picks, calendar: calendar,
                                        zh: deps.zh)
        } else {
            switch await ComposeSession(deps: deps).run(built.meta, photoIds: built.photoIds) {
            case .success(let composed):
                memory = composed.memory
                photoIds = composed.photoIds
            case .failure(let box): return box.attempt
            }
        }
        let record = PushRecord(pushId: UUID().uuidString, memory: memory, photoIds: photoIds,
                                createdAt: deps.now(), rank: group.rank, score: group.score.total,
                                bucket: memory.bucket, bucketId: group.score.bucket,
                                belongsTo: group.fragment.belongsTo, isDebug: true)
        do {
            try deps.records.save(record)
        } catch {
            return .stop(.backend(error.localizedDescription))
        }
        let identifier = PushIdentifier.make(record.pushId)
        guard await deps.notifier.schedule(record, identifier: identifier, at: nil, relevance: group.score.total)
        else { return .stop(.notificationsOff) }
        report(.scheduled(rank: group.rank, score: group.score.total))
        return .pushed
    }
}

/// How one group's try ended.
enum TriggerAttempt: Sendable {
    case pushed
    case rejected(String)
    case stop(TriggerFailure)
}

/// `TriggerAttempt` carried through `Result`'s failure.
struct TriggerAttemptBox: Error {
    let attempt: TriggerAttempt
    /// The HTTP status of the backend's answer that stopped it, when there
    /// was one (the repeat pass tells a refusal from an outage by it).
    let status: Int?
    /// The reason of the compose job's failed result that stopped it
    /// (`ComposeJobStatus.failed`, e.g. `model_error`), when that was it
    /// (the repeat pass tells an error on the theme from an outage by it).
    let jobReason: String?
    /// Too few photos were read because a suspension of the app cut reads
    /// short (`ComposeSession.read(within:now:)`): they say nothing of the
    /// photos (the repeat pass holds back without counting it).
    let readsSuspended: Bool
    init(_ attempt: TriggerAttempt, status: Int? = nil, jobReason: String? = nil, readsSuspended: Bool = false) {
        self.attempt = attempt
        self.status = status
        self.jobReason = jobReason
        self.readsSuspended = readsSuspended
    }
}

/// The library read, analysed, grouped and ranked for one press or one
/// scheduling run.
struct TriggerRanking: Sendable {
    static let groupingDays: Double = 61
    static let thresholdDays: Double = 90
    /// Place novelty looks back three months (decision 11-04).
    static let placeDays: Double = 90
    /// One photo's analysis gets this long before it counts as a failure.
    static let analysisTimeout: TimeInterval = 10

    /// Pushable fragments ranked at `now` (the phase-1 press order).
    let groups: [RankedGroup]
    /// Every fragment of the grouping, pushable or not.
    let fragments: [Fragment]
    /// Non-utility analyses of the recent photos.
    let analyses: [String: PhotoAnalysis]
    let library: [String: LibraryAsset]
    let prints: [String: Data]
    let analyzer: PhotoAnalyzing
    /// Recent photos left out as documents, receipts and the like.
    let utility: [String]
    /// Recent analysed non-utility photos, newest first.
    let recentIds: [String]
    /// The last 90 days' photo positions by photo and belongs-to day (N).
    let pastLocations: [PastLocation]
    /// The T the grouping used.
    let threshold: ThresholdResult

    /// FeaturePrint distance between two photo ids.
    func distance(_ first: String, _ second: String) -> Float? {
        guard let one = prints[first], let two = prints[second] else { return nil }
        return analyzer.distance((first, one), (second, two))
    }

    /// The fragment's preselected photos, as the AI would see them.
    func preselect(_ fragment: Fragment) -> [Preselected] {
        Preselector.select(fragment, analyses: analyses, library: library, distance: distance)
    }

    static func make(_ deps: TriggerDependencies, report: (TriggerProgress) async -> Void) async -> TriggerRanking {
        await make(library: deps.library, analyzer: deps.analyzer, analyses: deps.analyses, now: deps.now(),
                   calendar: deps.calendar, threshold: nil, groupingReport: deps.groupingReport,
                   themes: deps.themes, report: report)
    }

    // swiftlint:disable:next function_parameter_count
    static func make(library reader: PhotoLibraryReading, analyzer: PhotoAnalyzing, analyses store: AnalysisStore,
                     now: Date, calendar: Calendar, threshold stored: ThresholdResult?,
                     groupingReport: (@Sendable (Data) -> Void)?,
                     analysisTimeout: TimeInterval = analysisTimeout, themes: ThemePhotoStore? = nil,
                     report: (TriggerProgress) async -> Void) async -> TriggerRanking {
        let since = { (days: Double) in now.addingTimeInterval(-days * 86_400) }
        // The saved results are read once: their file names spare PhotoKit
        // calls, the recent ones need no analysis.
        let saved = store.loadAll()
        let fetched = await reader.assets(since: since(placeDays),
                                          knownFilenames: saved.compactMapValues(\.originalFilename))
        let eligible = fetched.filter { LibraryFilter.eligible($0, now: now) }
        let recent = eligible.filter { ($0.takenAt ?? .distantPast) >= since(groupingDays) }
        let bounded = BoundedAnalyzer(base: analyzer, seconds: analysisTimeout)
        let all = await analyze(recent, saved: saved, analyzer: bounded, store: store, themes: themes, now: now,
                                calendar: calendar, report: report)
        // What the library no longer holds (deleted, or past the window)
        // goes. Callers run only with access; an empty fetch -- a PhotoKit
        // error, access just taken away -- is never read as an empty library.
        if !fetched.isEmpty { store.prune(keeping: Set(fetched.map(\.id))) }
        let analyses = all.filter { !$0.value.isUtility }
        let utility = Set(all.filter(\.value.isUtility).keys)

        let threshold = stored ?? {
            let gapDates = eligible.filter { !utility.contains($0.id) }.compactMap(\.takenAt)
                .filter { $0 >= since(thresholdDays) }
            return PersonalThreshold.compute(gaps: PersonalThreshold.gaps(between: gapDates))
        }()
        let groupable = groupable(recent, analyses: analyses)
        let library = Dictionary(eligible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let prints = analyses.compactMapValues(\.featurePrint)
        let distance = { (first: String, second: String) -> Float? in
            guard let one = prints[first], let two = prints[second] else { return nil }
            return analyzer.distance((first, one), (second, two))
        }
        let grouping = FragmentGrouper.group(groupable, threshold: threshold, calendar: calendar, distance: distance)
        let past = pastLocations(eligible, calendar: calendar)
        var scores: [String: FragmentScore] = [:]
        for fragment in grouping.fragments {
            scores[ComposeMeta.groupKey(fragment)] = FragmentScorer.score(
                fragment, analyses: analyses, library: library, at: now, calendar: calendar, pastLocations: past,
                bucket: FragmentScorer.bucket(of: fragment, analyses: analyses), multiplier: 1.0)
        }
        if let sink = groupingReport,
           let data = GroupingReport.make(grouping, scores: scores, library: library, utility: Array(utility),
                                          calendar: calendar) {
            sink(data)
        }
        let scored = grouping.fragments.compactMap { fragment -> (Fragment, FragmentScore)? in
            guard let score = scores[ComposeMeta.groupKey(fragment)], score.pushable else { return nil }
            return (fragment, score)
        }
        let groups = scored.sorted { $0.1.total > $1.1.total }.enumerated().map {
            RankedGroup(rank: $0.offset + 1, fragment: $0.element.0, score: $0.element.1)
        }
        let recentIds = groupable.sorted { $0.takenAt > $1.takenAt }.map(\.id)
        return TriggerRanking(groups: groups, fragments: grouping.fragments, analyses: analyses, library: library,
                              prints: prints, analyzer: analyzer, utility: utility.sorted(), recentIds: recentIds,
                              pastLocations: past, threshold: threshold)
    }

    /// The recent photos to group: those with a non-utility analysis. A
    /// photo without one (unreadable, failed) sits this run out: it would
    /// be grouped, ranked and sent as if it were clean.
    private static func groupable(_ recent: [LibraryAsset], analyses: [String: PhotoAnalysis]) -> [GroupablePhoto] {
        recent.filter { analyses[$0.id] != nil }.compactMap { asset in
            asset.takenAt.map {
                GroupablePhoto(id: asset.id, takenAt: $0, location: asset.location, burstId: asset.burstId)
            }
        }
    }

    /// Where each photo was, by its belongs-to day (place novelty).
    private static func pastLocations(_ assets: [LibraryAsset], calendar: Calendar) -> [PastLocation] {
        assets.compactMap { asset in
            guard let point = asset.location, let date = asset.takenAt else { return nil }
            return PastLocation(id: asset.id, day: FragmentGrouper.belongsTo(date, calendar: calendar), point: point)
        }
    }

    // swiftlint:disable function_parameter_count
    /// Every recent photo's analysis: saved ones from disk, the rest read
    /// now (`PhotoCheckupRunner`, newest first, no deadline). With a theme
    /// store the same read writes those photos' repeat-theme records too.
    /// A photo V1 has already is never read again here for its theme record
    /// alone: the theme engine's own run does that backfill (it knows which
    /// photos give no vision), so V1's planning never waits on it. So a
    /// photo needs its theme record exactly when V1 reads it: the theme
    /// store is not loaded to spare the few re-writes of a record already
    /// there (an upsert replaces it).
    private static func analyze(_ assets: [LibraryAsset], saved: [String: PhotoAnalysis], analyzer: PhotoAnalyzing,
                                store: AnalysisStore, themes: ThemePhotoStore?, now: Date, calendar: Calendar,
                                report: (TriggerProgress) async -> Void) async -> [String: PhotoAnalysis] {
        let outcome = await PhotoCheckupRunner.run(
            assets, needsV1: { saved[$0] == nil }, needsTheme: { saved[$0] == nil },
            analyzer: analyzer,
            analyses: store, themes: themes, now: now, calendar: calendar, deadline: nil, report: report)
        var results = outcome.analyses
        for asset in assets { if let analysis = saved[asset.id] { results[asset.id] = analysis } }
        return results
    }
    // swiftlint:enable function_parameter_count
}

/// `base` with each analysis bounded: one that has not answered within
/// `seconds` (PhotoKit waiting on a photo it cannot fetch, a stuck Vision
/// request) is a failure, so one photo cannot stall the run. The late
/// call is not cancelled; its answer is dropped.
struct BoundedAnalyzer: PhotoAnalyzing {
    let base: PhotoAnalyzing
    let seconds: TimeInterval

    func analyze(_ id: String) async -> PhotoAnalysis? {
        let base = self.base
        return await TimeLimit.first(within: seconds) { await base.analyze(id) }
    }

    func checkup(_ id: String) async -> (analysis: PhotoAnalysis, theme: ThemeVision?)? {
        let base = self.base
        return await TimeLimit.first(within: seconds) { await base.checkup(id) }
    }

    func distance(_ first: (id: String, print: Data), _ second: (id: String, print: Data)) -> Float? {
        base.distance(first, second)
    }
}
