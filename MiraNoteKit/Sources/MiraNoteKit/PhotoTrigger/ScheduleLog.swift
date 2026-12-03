import Foundation

/// One scheduling run, for the debug page and the copied report.
public struct ScheduleRun: Codable, Equatable, Sendable {
    /// What one group's trip through the AI came to.
    public struct GroupOutcome: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable {
            case cachedOk, cachedRejected, ok, rejected, error, left
        }

        public var slotDay: String
        public var groupKey: String
        public var belongsTo: String
        public var outcome: Outcome
        public var seconds: Double
        public var message: String?

        public init(slotDay: String, groupKey: String, belongsTo: String, outcome: Outcome, seconds: Double,
                    message: String? = nil) {
            self.slotDay = slotDay
            self.groupKey = groupKey
            self.belongsTo = belongsTo
            self.outcome = outcome
            self.seconds = seconds
            self.message = message
        }
    }

    /// A night whose every candidate question had a type already asked on
    /// a night nearby: it asks the first anyway (handoff refine 4.3).
    public struct QuestionClash: Codable, Equatable, Sendable {
        public var slotDay: String
        /// The candidates' types, in the backend's order.
        public var types: [String]
        /// The types fixed on the nights nearby.
        public var nearby: [String]

        public init(slotDay: String, types: [String], nearby: [String]) {
            self.slotDay = slotDay
            self.types = types
            self.nearby = nearby
        }
    }

    /// What one repeat turn (or a night a repeat push holds) came to (J1, I4).
    public struct RepeatNight: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable {
            /// The night already held a repeat push: it stays.
            case kept
            case scheduled
            /// Round 2 or the compose found no theme, or turned down the one
            /// tried (it rests): a life night, the turn still owed.
            case owed
            /// Round 2 or the compose could not be reached, could not read
            /// the theme's photos or erred on its request: a life night, no
            /// theme rests (until its third such ending in a row: `owed`).
            case unavailable
            /// Round 2 passed but the push could not be scheduled (notifications
            /// refused, the fake AI switched off, the night's life push now
            /// locked): a life night, no theme rests.
            case notScheduled

            /// An outcome a newer build wrote reads as `owed`: a life night.
            public init(from decoder: Decoder) throws {
                let raw = try decoder.singleValueContainer().decode(String.self)
                self = Outcome(rawValue: raw) ?? .owed
            }
        }

        public var slotDay: String
        public var outcome: Outcome
        public var themeName: String?
        /// Why the round-2 tries of this turn failed, one each.
        public var tries: [String]
        /// Round-2 calls this turn made.
        public var calls: Int

        public init(slotDay: String, outcome: Outcome, themeName: String? = nil, tries: [String] = [],
                    calls: Int = 0) {
            self.slotDay = slotDay
            self.outcome = outcome
            self.themeName = themeName
            self.tries = tries
            self.calls = calls
        }
    }

    public var startedAt: Date
    public var finishedAt: Date
    /// `foreground`, `menu`, `replan`, `timeZone`, `clearAll`.
    public var trigger: String
    public var fragments: Int
    public var candidates: Int
    public var aiSent: Int
    public var groups: [GroupOutcome]
    public var scheduledDays: [String]
    /// Slot day -> why nothing was scheduled: `noCandidate`, `aiError`,
    /// `leftBeforeResult`, `notificationsOff`, `photosDenied`.
    public var emptyDays: [String: String]
    public var error: String?
    /// Nights that asked a question whose type was taken nearby.
    public var questionClashes: [QuestionClash]
    /// The repeat turns and repeat-held nights, in night order; nil in runs
    /// without repeat themes and in runs logged before them.
    public var repeatNights: [RepeatNight]?

    public init(startedAt: Date, finishedAt: Date, trigger: String, fragments: Int = 0, candidates: Int = 0,
                aiSent: Int = 0, groups: [GroupOutcome] = [], scheduledDays: [String] = [],
                emptyDays: [String: String] = [:], error: String? = nil, questionClashes: [QuestionClash] = [],
                repeatNights: [RepeatNight]? = nil) {
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.trigger = trigger
        self.fragments = fragments
        self.candidates = candidates
        self.aiSent = aiSent
        self.groups = groups
        self.scheduledDays = scheduledDays
        self.emptyDays = emptyDays
        self.error = error
        self.questionClashes = questionClashes
        self.repeatNights = repeatNights
    }

    private enum CodingKeys: String, CodingKey {
        case startedAt, finishedAt, trigger, fragments, candidates, aiSent, groups, scheduledDays, emptyDays, error
        case questionClashes, repeatNights
    }

    /// Runs logged before question clashes were kept decode with none.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        finishedAt = try container.decode(Date.self, forKey: .finishedAt)
        trigger = try container.decode(String.self, forKey: .trigger)
        fragments = try container.decode(Int.self, forKey: .fragments)
        candidates = try container.decode(Int.self, forKey: .candidates)
        aiSent = try container.decode(Int.self, forKey: .aiSent)
        groups = try container.decode([GroupOutcome].self, forKey: .groups)
        scheduledDays = try container.decode([String].self, forKey: .scheduledDays)
        emptyDays = try container.decode([String: String].self, forKey: .emptyDays)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        questionClashes = try container.decodeIfPresent([QuestionClash].self, forKey: .questionClashes) ?? []
        repeatNights = try container.decodeIfPresent([RepeatNight].self, forKey: .repeatNights)
    }

    /// A run error, or a group that failed.
    public var hasError: Bool {
        error != nil || groups.contains { $0.outcome == .error }
    }
}

/// Counts that outlive single runs.
public struct ScheduleCounters: Codable, Equatable, Sendable {
    /// Days that ended unscheduled because the app left while the job was out.
    public var leftBeforeResult: Int

    public init(leftBeforeResult: Int = 0) {
        self.leftBeforeResult = leftBeforeResult
    }
}

/// The last 20 runs and the counters, as one JSON file. A missing or
/// damaged file loads as empty.
public struct ScheduleLogStore: Sendable {
    static let keepRuns = 20

    private struct Contents: Codable {
        var runs: [ScheduleRun] = []
        var counters = ScheduleCounters()
    }

    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    /// `Application Support/PhotoTrigger/schedule-log.json`.
    public static var defaultFile: URL {
        PhotoTriggerPaths.root.appendingPathComponent("schedule-log.json")
    }

    /// Newest first, at most 20.
    public func runs() -> [ScheduleRun] {
        load().runs
    }

    public func append(_ run: ScheduleRun) throws {
        var contents = load()
        contents.runs = Array(([run] + contents.runs).prefix(Self.keepRuns))
        try save(contents)
    }

    public func counters() -> ScheduleCounters {
        load().counters
    }

    public func bumpLeftBeforeResult(by amount: Int) throws {
        var contents = load()
        contents.counters.leftBeforeResult += amount
        try save(contents)
    }

    public func clear() throws {
        try save(Contents())
    }

    private func load() -> Contents {
        guard let data = try? Data(contentsOf: file),
              let value = try? TriggerMemory.decoder.decode(Contents.self, from: data) else { return Contents() }
        return value
    }

    private func save(_ contents: Contents) throws {
        try PhotoTriggerPaths.prepare(file.deletingLastPathComponent())
        try TriggerMemory.encoder.encode(contents).write(to: file, options: .atomic)
    }
}
