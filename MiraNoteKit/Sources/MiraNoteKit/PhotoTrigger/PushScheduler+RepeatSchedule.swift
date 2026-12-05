import Foundation

/// What became of a night's repeat push.
enum RepeatPushResult: Sendable, Equatable {
    case scheduled
    /// The compose turned it down, with the backend's message (decision 8).
    case rejected(String)
    /// The compose could not be reached, timed out, was rate limited, gave
    /// any other HTTP error (401, 403, 404, 408, 5xx...) or no JSON
    /// (decision 7), its job failed for any other reason than an error on
    /// the request, a suspension of the app cut the photo reads short, or
    /// the sign-in had ended (R14 c): no theme rests.
    case unavailable(String)
    /// Too few of the photos could be read (not downloaded yet): counted
    /// toward resting the theme (`PushScheduler.troubledTriesBeforeRest`).
    case unreadable(String)
    /// The compose refused the request as malformed, too large or
    /// unprocessable (400, 413, 422), or its job failed on it
    /// (`model_error`, `bad_request`): an error, not a judgment of the
    /// theme, counted as `unreadable` is (owner decision C, 12-02).
    case erred(String)
    /// Not saved, not taken by the system, the night's life push now fires
    /// within the hour, a fake-AI memory with the switch off, the theme
    /// blocked while it was composed, or the slot no longer
    /// `PushScheduler.repeatSlotLead` ahead.
    case notScheduled
    /// Cleared or turned off meanwhile: nothing of it is left.
    case cancelled
}

/// Scheduling a repeat theme's push for a night (spec 6.13, K2).
extension PushScheduler {
    /// The notification relevance of a repeat push.
    static let repeatRelevance = 0.5

    /// Composes `passed` and schedules it at `slot` as `schedule(...)` does
    /// a life night: the record, the notification, the ledger row, then
    /// the night's life push taken back (`.replaced`). The question keeps
    /// off the types asked on the nights around `slot`.
    func scheduleRepeat(_ passed: PassedTheme, slot: Date, context: ThemePushContext,
                        generation mine: Int) async -> RepeatPushResult {
        let calendar = context.calendar
        let built = repeatMeta(passed, context: context,
                               nearby: QuestionPicker.nearbyTypes(deps.ledger.load(), around: slot, calendar: calendar))
        let composed: ComposeSession.Composed
        switch await composeRepeat(built, context: context) {
        case .success(let value): composed = value
        case .failure(let box):
            guard stillRunning(mine) else { return .cancelled }
            switch box.attempt {
            // Photos not read (iCloud): a passing failure, until it happens too often.
            // Reads a suspension of the app cut short say nothing of the photos.
            case .rejected(let message) where message == ComposeSession.unreadableMessage:
                return box.readsSuspended ? .unavailable(ComposeSession.suspendedMessage) : .unreadable(message)
            case .rejected(let message): return .rejected(message)
            case .stop where Self.isThemeError(box.status) || Self.isThemeError(jobReason: box.jobReason):
                return .erred(Self.describe(box.attempt))
            case .stop: return .unavailable(Self.describe(box.attempt))
            case .pushed: return .notScheduled
            }
        }
        guard stillRunning(mine) else { return .cancelled }
        // The compose may have run into the hour before the night's life push fires: it stays.
        guard fakeAIAllows(composed.memory), !lifeLocked(on: slot, calendar: calendar) else { return .notScheduled }
        return await scheduleComposed(composed, of: passed.info, groupKey: built.meta.groupKey, slot: slot,
                                      context: context, generation: mine)
    }

    /// The statuses with which the compose refuses the theme's own request:
    /// malformed, too large, unprocessable.
    static let themeErrorStatuses: Set<Int> = [400, 413, 422]

    /// A compose stopped with `status` erred on the theme's own request.
    static func isThemeError(_ status: Int?) -> Bool {
        status.map(themeErrorStatuses.contains) ?? false
    }

    /// The reasons with which a compose job fails on the theme's own
    /// request: the model failed on it other than by timing out, or the
    /// job crashed (`model_error`); the backend refused it (`bad_request`).
    /// Any other -- `timeout`, an answer that does not decode
    /// (`bad_response`), one this build does not know -- is an outage.
    static let themeErrorJobReasons: Set<String> = ["model_error", "bad_request"]

    /// A compose job that failed with `jobReason` erred on the theme's own request.
    static func isThemeError(jobReason: String?) -> Bool {
        jobReason.map(themeErrorJobReasons.contains) ?? false
    }

    /// How far ahead a repeat push's slot must still be when it is written.
    static let repeatSlotLead: TimeInterval = 60

    // swiftlint:disable function_parameter_count
    /// The record, the notification at `slot`, the ledger row, then the
    /// night's life push taken back. Nothing when the compose ran so long
    /// that `slot` is not `repeatSlotLead` ahead any more: its trigger
    /// would not fire, and a reconcile would mark it delivered.
    private func scheduleComposed(_ composed: ComposeSession.Composed, of theme: RepeatPushInfo, groupKey: String,
                                  slot: Date, context: ThemePushContext,
                                  generation mine: Int) async -> RepeatPushResult {
        guard slot.timeIntervalSince(deps.now()) >= Self.repeatSlotLead else { return .notScheduled }
        let calendar = context.calendar
        let nearby = QuestionPicker.nearbyTypes(deps.ledger.load(), around: slot, calendar: calendar)
        let (memory, clashed) = QuestionPicker.picking(composed.memory, nearby: nearby)
        let shown = Self.shown(composed.photoIds)
        let belongsTo = shown.last.flatMap { context.days[$0] } ?? ""
        let pushId = UUID().uuidString
        let record = PushRecord(
            pushId: pushId, memory: memory, photoIds: composed.photoIds, createdAt: deps.now(), rank: 1,
            score: Self.themeScore.total,
            bucket: memory.bucket.isEmpty ? deps.zh(PushBucket.other.catalogKey) : memory.bucket, bucketId: .other,
            belongsTo: belongsTo, isDebug: false, mode: RepeatComposeMeta.mode, themeId: theme.themeId,
            themeName: theme.themeName, roundUsages: theme.roundUsages, roundTwoTries: theme.roundTwoTries,
            themeScore: theme.themeScore)
        guard (try? deps.records.save(record)) != nil else { return .notScheduled }
        let identifier = PushIdentifier.make(pushId)
        adding.insert(identifier)
        defer { adding.remove(identifier) }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: slot)
        guard await deps.notifications.schedule(record, identifier: identifier, at: parts,
                                                relevance: Self.repeatRelevance)
        else {
            try? deps.records.remove(pushId)
            return .notScheduled
        }
        // Read last before the row is written (no wait in between): a theme
        // blocked while this run composed it has no row yet to take back.
        guard stillRunning(mine), fakeAIAllows(composed.memory), !themeRefused(theme.themeId) else {
            // Cleared, turned off, the fake AI switched off or the theme
            // blocked while it was being scheduled: take it back.
            await deps.notifications.removePending([identifier])
            try? deps.records.remove(pushId)
            return stillRunning(mine) ? .notScheduled : .cancelled
        }
        var entry = LedgerEntry(
            pushId: pushId, belongsTo: belongsTo, groupKey: groupKey, photoIds: shown, bucket: .other,
            place: nil, score: Self.themeScore, body: memory.push.body, question: memory.ending.question,
            questionType: memory.ending.questionType, scheduledFor: slot)
        entry.mark(theme)
        try? deps.ledger.append(entry)
        if clashed {
            work.questionClashes.append(ScheduleRun.QuestionClash(
                slotDay: SchedulePlanner.day(slot, calendar: calendar),
                types: composed.memory.ending.questions.map(\.type), nearby: nearby))
        }
        await removeActive(.replaced) { !$0.isRepeat && calendar.isDate($0.scheduledFor, inSameDayAs: slot) }
        return .scheduled
    }
    // swiftlint:enable function_parameter_count

    /// `themeId` is blocked or sensitive now, or its big theme is.
    private func themeRefused(_ themeId: String) -> Bool {
        guard let engine = deps.themeEngine else { return false }
        return Self.refusedThemes(engine.deps.themes.load()).contains(themeId)
    }
}
