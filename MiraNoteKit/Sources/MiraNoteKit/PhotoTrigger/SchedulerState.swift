import Foundation

/// A backend job submitted and not yet collected.
public struct OutstandingJob: Codable, Equatable, Sendable {
    public var jobId: String
    public var submittedAt: Date
    public var slotDay: String
    /// "P1" -> localIdentifier as sent; nil in jobs saved before it was kept.
    public var photoIds: [String: String]?

    public init(jobId: String, submittedAt: Date, slotDay: String, photoIds: [String: String]? = nil) {
        self.jobId = jobId
        self.submittedAt = submittedAt
        self.slotDay = slotDay
        self.photoIds = photoIds
    }
}

/// What the scheduler remembers between runs.
public struct SchedulerState: Codable, Equatable, Sendable {
    public var lastFullRunAt: Date?
    public var lastRunLeftDaysUnfilled: Bool
    public var timeZoneId: String?
    public var threshold: ThresholdResult?
    public var thresholdComputedAt: Date?
    /// AI cache key -> job.
    public var outstanding: [String: OutstandingJob]
    /// The copy rules the scheduled pushes were written under
    /// (`TriggerMemory.copyVersion`); nil before versions were kept.
    public var copyVersion: String?
    /// When a repeat or fill turn last could not reach round 2 or the
    /// compose (or the sign-in had ended): no new repeat turn runs for
    /// `PushScheduler.repeatBackoff` after it. Nil when none is held back,
    /// and in state saved before it was kept.
    public var repeatUnavailableAt: Date?
    /// Theme id -> how many repeat or fill turns in a row ended in trouble:
    /// its photos could not be read, or round 2 or the compose erred on its
    /// request (`PushScheduler.troubledTriesBeforeRest`). Nil when none is
    /// counting, and in state saved before it was kept. Stored under its
    /// first name, `repeatUnreadable`, so a count saved then still loads.
    public var repeatTroubles: [String: Int]?

    /// T is recomputed when older than this.
    static let thresholdMaxAge: TimeInterval = 7 * 86_400

    public init(lastFullRunAt: Date? = nil, lastRunLeftDaysUnfilled: Bool = false, timeZoneId: String? = nil,
                threshold: ThresholdResult? = nil, thresholdComputedAt: Date? = nil,
                outstanding: [String: OutstandingJob] = [:], copyVersion: String? = nil,
                repeatUnavailableAt: Date? = nil, repeatTroubles: [String: Int]? = nil) {
        self.lastFullRunAt = lastFullRunAt
        self.lastRunLeftDaysUnfilled = lastRunLeftDaysUnfilled
        self.timeZoneId = timeZoneId
        self.threshold = threshold
        self.thresholdComputedAt = thresholdComputedAt
        self.outstanding = outstanding
        self.copyVersion = copyVersion
        self.repeatUnavailableAt = repeatUnavailableAt
        self.repeatTroubles = repeatTroubles
    }

    private enum CodingKeys: String, CodingKey {
        case lastFullRunAt, lastRunLeftDaysUnfilled, timeZoneId, threshold, thresholdComputedAt, outstanding
        case copyVersion, repeatUnavailableAt
        case repeatTroubles = "repeatUnreadable"
    }

    /// No T yet, or T is 7 days old or more.
    public func needsThreshold(now: Date) -> Bool {
        guard threshold != nil, let computed = thresholdComputedAt else { return true }
        return now.timeIntervalSince(computed) >= Self.thresholdMaxAge
    }
}

/// The scheduler state as one JSON file. A missing or damaged file loads as empty.
public struct SchedulerStateStore: Sendable {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    /// `Application Support/PhotoTrigger/scheduler-state.json`.
    public static var defaultFile: URL {
        PhotoTriggerPaths.root.appendingPathComponent("scheduler-state.json")
    }

    public func load() -> SchedulerState {
        guard let data = try? Data(contentsOf: file),
              let value = try? TriggerMemory.decoder.decode(SchedulerState.self, from: data) else {
            return SchedulerState()
        }
        return value
    }

    public func save(_ state: SchedulerState) throws {
        try PhotoTriggerPaths.prepare(file.deletingLastPathComponent())
        try TriggerMemory.encoder.encode(state).write(to: file, options: .atomic)
    }

    /// Deletes the file (back to empty).
    public func clear() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    public func update(_ change: (inout SchedulerState) -> Void) throws {
        var value = load()
        change(&value)
        try save(value)
    }
}
