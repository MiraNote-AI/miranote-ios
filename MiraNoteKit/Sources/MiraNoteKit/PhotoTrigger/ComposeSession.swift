import Foundation

/// One group's round trip to the backend (handoff 5): read and prepare the
/// photos (a photo that cannot be read within 20 s is left out and the
/// rest renumbered; under three left, the group does not pass), submit,
/// then poll every 5 s for up to 6 minutes of waiting (the backend's own
/// cap is 5 minutes, per the 2026-11-01 contract change). A 429 waits 10 s;
/// an expired job is submitted once more; a submit or poll cut short (no
/// connection, the app went to the background) is tried up to three times,
/// as is a poll answered by a server error or a body that is not JSON.
/// The budget counts the waits, so time spent suspended in the background
/// does not use it up. A repeat theme's meta goes the same way
/// (`ComposeRequest`), with its own fewest photos and days.
struct ComposeSession {
    static let pollInterval: TimeInterval = 5
    static let rateLimitWait: TimeInterval = 10
    static let budget: TimeInterval = 360
    /// Consecutive transport failures tolerated while submitting or polling.
    static let transportRetries = 3
    /// How long one photo may take to read before it is left out.
    static let readTimeout: TimeInterval = 20
    /// How much longer than its limit, by the clock, a read that gave
    /// nothing may have taken before the app is taken to have been
    /// suspended meanwhile (the limit's wait runs on while it is).
    static let suspendedSlack: TimeInterval = 10
    /// The message of a group with too few readable photos (a catalog key).
    static let unreadableMessage = "Too few of its photos could be read"
    /// The message of a group whose reads a suspension of the app cut
    /// short: on resume the read limit had long passed.
    static let suspendedMessage = "Too few of its photos were read before the app was suspended"
    /// A meta that cannot be encoded is never sent (it cannot happen with
    /// the metas the Kit builds); it stops as the backend's 400 would.
    static let unencodable = TriggerFailure.backend("HTTP 400")

    let library: PhotoLibraryReading
    let client: ComposeClient
    let sleep: @Sendable (TimeInterval) async throws -> Void
    /// The clock a read lost to a suspension of the app is told by.
    let now: @Sendable () -> Date

    init(library: PhotoLibraryReading, client: ComposeClient,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.library = library
        self.client = client
        self.sleep = sleep
        self.now = now
    }

    init(deps: TriggerDependencies) {
        self.init(library: deps.library, client: deps.client, sleep: deps.sleep)
    }

    /// What came back, and the numbering actually sent.
    struct Composed {
        let memory: TriggerMemory
        let photoIds: [String: String]
    }

    /// A group ready to submit: the meta of the photos that could be read,
    /// their numbering, and their upload files.
    struct Prepared: Sendable {
        let meta: ComposeMeta
        let photoIds: [String: String]
        let photos: [UploadPhoto]

        var uploads: [(id: String, jpeg: Data)] { photos.map { (id: $0.id, jpeg: $0.jpeg) } }
    }

    /// One prepared photo: its number in the request and its JPEG.
    struct UploadPhoto: Sendable {
        let id: String
        let jpeg: Data
    }

    private enum Step {
        case wait
        case done(Result<TriggerMemory, TriggerAttemptBox>)
        case resubmit
    }

    /// The meta's photos, read and prepared for upload (768 px, no
    /// metadata), keyed by their localIdentifiers; and whether a read was
    /// lost to a suspension of the app (`read(within:now:)`).
    private func uploads(_ numbers: [String], photoIds: [String: String]) async
        -> (jpegs: [String: Data], suspended: Bool) {
        var prepared: [String: Data] = [:]
        var suspended = false
        let library = self.library
        for number in numbers {
            // Cancelled (the trigger turned off): no more photos are read.
            guard !Task.isCancelled else { break }
            guard let id = photoIds[number] else { continue }
            let read = await Self.read(within: Self.readTimeout, now: now) { await library.uploadData(for: id) }
            suspended = suspended || read.suspended
            guard let data = read.value, let jpeg = UploadImage.prepare(data) else { continue }
            prepared[id] = jpeg
        }
        return (prepared, suspended)
    }

    /// `meta` with only the photos that could be read, numbered P1... again.
    static func keeping(_ meta: ComposeMeta, photoIds: [String: String], read: Set<String>)
        -> (meta: ComposeMeta, photoIds: [String: String]) {
        var numbers: [String: String] = [:]
        var photos: [ComposeMeta.Photo] = []
        for photo in meta.photos {
            guard let id = photoIds[photo.id], read.contains(id) else { continue }
            let number = "P\(photos.count + 1)"
            numbers[number] = id
            photos.append(ComposeMeta.Photo(
                id: number, takenAt: photo.takenAt, labels: photo.labels, faces: photo.faces,
                favorite: photo.favorite, edited: photo.edited, represents: photo.represents
            ))
        }
        let all = photos.count == meta.photos.count
        let kept = ComposeMeta(groupKey: meta.groupKey, date: meta.date, weekday: meta.weekday,
                               startTime: meta.startTime, endTime: meta.endTime, place: meta.place,
                               rawCount: meta.rawCount, coversAll: meta.coversAll && all,
                               recentQuestionTypes: meta.recentQuestionTypes, bucket: meta.bucket, tz: meta.tz,
                               photos: photos)
        return (kept, numbers)
    }

    /// The photos read and the meta renumbered; nil when under three could be read.
    func prepare(_ meta: ComposeMeta, photoIds: [String: String]) async -> Prepared? {
        guard let sent = await prepared(meta, photoIds: photoIds).ready else { return nil }
        return Prepared(meta: sent.meta, photoIds: sent.photoIds, photos: sent.photos)
    }

    /// Any meta ready to submit, as `Prepared`.
    private struct Ready<Meta: ComposeRequest> {
        let meta: Meta
        let photoIds: [String: String]
        let photos: [UploadPhoto]
    }

    /// The photos read and `meta` renumbered (P1... again); nil when those
    /// read are not enough to go (`ComposeRequest.isEnough`). `suspended`:
    /// a read was lost to a suspension of the app.
    private func prepared<Meta: ComposeRequest>(_ meta: Meta, photoIds: [String: String]) async
        -> (ready: Ready<Meta>?, suspended: Bool) {
        let (read, suspended) = await uploads(meta.photoNumbers, photoIds: photoIds)
        let kept = meta.keeping(Set(meta.photoNumbers.filter { photoIds[$0].map { read[$0] != nil } ?? false }))
        guard kept.meta.isEnough else { return (nil, suspended) }
        var ids: [String: String] = [:]
        var photos: [UploadPhoto] = []
        for number in kept.meta.photoNumbers {
            guard let old = kept.numbers[number], let id = photoIds[old], let jpeg = read[id] else { continue }
            ids[number] = id
            photos.append(UploadPhoto(id: number, jpeg: jpeg))
        }
        return (Ready(meta: kept.meta, photoIds: ids, photos: photos), suspended)
    }

    func run<Meta: ComposeRequest>(_ meta: Meta, photoIds: [String: String]) async
        -> Result<Composed, TriggerAttemptBox> {
        let read = await prepared(meta, photoIds: photoIds)
        guard let sent = read.ready else {
            // A read lost to a suspension says nothing of the photos (the repeat pass tells it apart).
            return .failure(TriggerAttemptBox(.rejected(Self.unreadableMessage), readsSuspended: read.suspended))
        }
        guard let json = try? sent.meta.encoded() else {
            return .failure(TriggerAttemptBox(.stop(Self.unencodable), status: 400))
        }
        let uploads = sent.photos.map { (id: $0.id, jpeg: $0.jpeg) }
        return await compose(metaJSON: json, photos: uploads).map { Composed(memory: $0, photoIds: sent.photoIds) }
    }

    private func compose(metaJSON: Data, photos: [(id: String, jpeg: Data)])
        async -> Result<TriggerMemory, TriggerAttemptBox> {
        var waited: TimeInterval = 0
        var resubmitted = false
        var transportFailures = 0
        var jobId: String
        switch await submit(metaJSON: metaJSON, photos: photos, waited: &waited) {
        case .success(let id): jobId = id
        case .failure(let box): return .failure(box)
        }
        // A cancelled task's sleeps return at once: stop instead of polling nonstop.
        while waited < Self.budget, !Task.isCancelled {
            try? await sleep(Self.pollInterval)
            waited += Self.pollInterval
            switch await pollOnce(jobId, waited: &waited, transportFailures: &transportFailures) {
            case .wait:
                continue
            case .done(let result):
                return result
            case .resubmit:
                guard !resubmitted else { return .failure(TriggerAttemptBox(.stop(.aiTimeout))) }
                resubmitted = true
                switch await submit(metaJSON: metaJSON, photos: photos, waited: &waited) {
                case .success(let id): jobId = id
                case .failure(let box): return .failure(box)
                }
            }
        }
        return .failure(TriggerAttemptBox(.stop(.aiTimeout)))
    }

    private func pollOnce(_ jobId: String, waited: inout TimeInterval, transportFailures: inout Int) async -> Step {
        let status: ComposeJobStatus
        do {
            status = try await client.poll(jobId)
            transportFailures = 0
        } catch ComposeError.rateLimited {
            try? await sleep(Self.rateLimitWait)
            waited += Self.rateLimitWait
            return .wait
        } catch {
            guard Self.isTransient(error) else {
                return .done(.failure(Self.stop(for: error)))
            }
            transportFailures += 1
            guard transportFailures >= Self.transportRetries else { return .wait }
            return .done(.failure(Self.stop(for: error)))
        }
        switch status {
        case .running: return .wait
        case .ok(let memory): return .done(.success(memory))
        case .rejected(_, let message): return .done(.failure(TriggerAttemptBox(.rejected(message))))
        case .failed(let reason, let message):
            let failure: TriggerFailure = reason == "timeout" ? .aiTimeout
                : .backend(message.isEmpty ? reason : message)
            return .done(.failure(TriggerAttemptBox(.stop(failure), jobReason: reason)))
        case .expired: return .resubmit
        }
    }

    /// The job id. No connection is tried again, 5 s apart, three times in all.
    func submit(_ meta: ComposeMeta, photos: [(id: String, jpeg: Data)], waited: inout TimeInterval)
        async -> Result<String, TriggerAttemptBox> {
        guard let json = try? meta.encoded() else {
            return .failure(TriggerAttemptBox(.stop(Self.unencodable), status: 400))
        }
        return await submit(metaJSON: json, photos: photos, waited: &waited)
    }

    private func submit(metaJSON: Data, photos: [(id: String, jpeg: Data)], waited: inout TimeInterval)
        async -> Result<String, TriggerAttemptBox> {
        var transportFailures = 0
        // A cancelled task's sleeps return at once: stop instead of polling nonstop.
        while waited < Self.budget, !Task.isCancelled {
            do {
                return .success(try await client.submit(metaJSON: metaJSON, photos: photos))
            } catch ComposeError.rateLimited {
                try? await sleep(Self.rateLimitWait)
                waited += Self.rateLimitWait
            } catch ComposeError.unreachable {
                transportFailures += 1
                guard transportFailures < Self.transportRetries else {
                    return .failure(TriggerAttemptBox(.stop(.backendUnreachable)))
                }
                try? await sleep(Self.pollInterval)
                waited += Self.pollInterval
            } catch {
                return .failure(Self.stop(for: error))
            }
        }
        return .failure(TriggerAttemptBox(.stop(.aiTimeout)))
    }

    /// `work`'s answer, or nil when it takes longer than `seconds` (PhotoKit
    /// may never answer for a photo it cannot fetch).
    static func first<Value: Sendable>(within seconds: TimeInterval,
                                       _ work: @escaping @Sendable () async -> Value?) async -> Value? {
        await withCheckedContinuation { continuation in
            let once = OnceContinuation(continuation)
            Task { once.resume(await work()) }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                once.resume(nil)
            }
        }
    }

    /// `work`'s answer within `seconds` (`first(within:)`), and whether it
    /// was lost to a suspension of the app: nothing came back, far later
    /// than `seconds` by `now` (`overran`).
    static func read<Value: Sendable>(within seconds: TimeInterval, now: @Sendable () -> Date,
                                      _ work: @escaping @Sendable () async -> Value?) async
        -> (value: Value?, suspended: Bool) {
        let began = now()
        let value = await first(within: seconds, work)
        return (value, value == nil && overran(seconds, since: began, now: now()))
    }

    /// `now` is more than `suspendedSlack` past `limit` after `began`: a
    /// wait of `limit` (which runs on while the app is suspended) ended so
    /// late that the app was not running for most of it.
    static func overran(_ limit: TimeInterval, since began: Date, now: Date) -> Bool {
        now.timeIntervalSince(began) > limit + suspendedSlack
    }

    /// A poll error worth asking again: no connection, a server or gateway
    /// error (5xx, a tunnel's 52x), or a body that is not the JSON asked for
    /// (a captive portal's page). It counts toward `transportRetries`.
    static func isTransient(_ error: Error) -> Bool {
        switch error as? ComposeError {
        case .unreachable: return true
        case .server(let status): return status >= 500 || status == 200
        default: return false
        }
    }

    /// The stop for `error`, with its HTTP status when it carries one.
    static func stop(for error: Error) -> TriggerAttemptBox {
        TriggerAttemptBox(.stop(failure(for: error)), status: status(of: error))
    }

    /// The HTTP status behind `error`; nil for no connection or a non-HTTP error.
    static func status(of error: Error) -> Int? {
        switch error as? ComposeError {
        case .badRequest: return 400
        case .unauthorized: return 401
        case .rateLimited: return 429
        case .server(let status): return status
        case .unreachable, .none: return nil
        }
    }

    static func failure(for error: Error) -> TriggerFailure {
        // The HTTP client ends a sign-in the server refused twice: not a
        // backend out of reach.
        if error as? AccountError == .signedOut { return .signedOut }
        switch error as? ComposeError {
        case .unreachable, .none: return .backendUnreachable
        case .unauthorized: return .unauthorized
        case .badRequest(let message): return .backend(message.isEmpty ? "HTTP 400" : message)
        case .rateLimited: return .aiTimeout
        case .server(let status): return .backend("HTTP \(status)")
        }
    }
}

/// A meta `ComposeSession` can send: its photo numbers, whether its photos
/// are enough to go, and itself with only some photos, numbered P1... again.
protocol ComposeRequest: Sendable {
    /// "P1"..., in the order sent.
    var photoNumbers: [String] { get }
    /// Its photos may go. False once too few were read: the group does not pass.
    var isEnough: Bool { get }
    /// Only the photos numbered in `read`, in the same order, numbered
    /// P1... again; and each new number's old one.
    func keeping(_ read: Set<String>) -> (meta: Self, numbers: [String: String])
    /// The `meta` field as sent.
    func encoded() throws -> Data
}

extension ComposeMeta: ComposeRequest {
    var photoNumbers: [String] { photos.map(\.id) }
    var isEnough: Bool { photos.count >= FragmentGrouper.minimumUnique }

    func keeping(_ read: Set<String>) -> (meta: ComposeMeta, numbers: [String: String]) {
        let own = Dictionary(photoNumbers.map { ($0, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = ComposeSession.keeping(self, photoIds: own, read: read)
        return (kept.meta, kept.photoIds)
    }
}

/// `ComposeSession.first(within:)` for the app: async work that may never
/// answer (PhotoKit, an iCloud download), bounded.
public enum TimeLimit {
    /// `work`'s answer, or nil when it takes longer than `seconds`. `work`
    /// is not cancelled; its late answer is dropped.
    public static func first<Value: Sendable>(within seconds: TimeInterval,
                                              _ work: @escaping @Sendable () async -> Value?) async -> Value? {
        await ComposeSession.first(within: seconds, work)
    }
}

/// Resumes a continuation once, whoever comes first.
private final class OnceContinuation<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?

    init(_ continuation: CheckedContinuation<Value?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value?) {
        let pending = lock.withLock { () -> CheckedContinuation<Value?, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}
