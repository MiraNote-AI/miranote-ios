import CryptoKit
import Foundation

/// The outbox (design.md 5.2): sends queued writes in order, retries what
/// the network or the server failed, and stops on a refusal.
extension SharingEngine {
    /// Retries wait 2 s, 4 s, 8 s ... and at most 5 minutes, forever.
    static func backoff(attempts: Int) -> TimeInterval {
        min(300, 2 * pow(2, Double(max(0, attempts - 1))))
    }

    func kick() {
        guard runsOnItsOwn else { return }
        Task { await drain() }
    }

    /// Sends every operation that is due, one at a time, oldest first
    /// (`nextDue`). Signed out, nothing goes. Once something went, a pull
    /// follows (design.md 5.1: right after its own write).
    public func drain() async {
        guard !draining, accountID() != nil else { return }
        draining = true
        var wrote = false
        while let operation = nextDue() {
            inFlight = operation.id
            let outcome = await send(operation)
            inFlight = nil
            if case .paused = outcome { break }
            if case .done = outcome { wrote = true }
            finish(operation, outcome)
        }
        draining = false
        scheduleWake()
        if wrote, runsOnItsOwn { Task { await pull(.afterWrite) } }
    }

    /// The first operation that may go now, oldest first (design.md 5.2).
    /// One about a page (its files, its save, its delete) waits for the
    /// earlier ones of that page and for the earlier ones about its
    /// collection, not for other pages': another page's upload backing off
    /// does not hold it (ios #344). One about the collection (create,
    /// rename, delete, leave, a member change; the profile on its own)
    /// waits for everything before it there, and holds everything after
    /// it. A stopped one holds back its page, or its whole collection if
    /// it was about the collection; the rest go on.
    func nextDue() -> OutboxOperation? {
        let time = now()
        var order = OutboxOrder()
        for operation in library.outbox {
            guard order.admits(operation) else { continue }
            if (operation.notBefore ?? .distantPast) <= time { return operation }
        }
        return nil
    }

    enum Outcome {
        case done
        /// Again after the server's `Retry-After`, or the backoff.
        case retry(after: TimeInterval?)
        case stop(SharingFailure)
        /// Signed out: everything waits for the next sign-in.
        case paused
    }

    private func send(_ operation: OutboxOperation) async -> Outcome {
        do {
            try await perform(operation)
            return .done
        } catch {
            return outcome(of: operation, failing: SharingError(error))
        }
    }

    private func outcome(of operation: OutboxOperation, failing error: SharingError) -> Outcome {
        if let outcome = pageOutcome(of: operation, failing: error) { return outcome }
        switch error {
        case .signedOut:
            return .paused
        case .refused(403, .notMember, _):
            // No longer in it (removed, or the collection went): it leaves
            // this phone, as a sync's `removed` does (api #174).
            if let collectionID = operation.collectionID { drop(collectionID, why: .removed) }
            return .done
        case .rateLimited(let seconds):
            return .retry(after: seconds)
        case .refused(404, _, _) where operation.isRemoval:
            // Already gone: deleting or leaving is done.
            return .done
        default:
            break
        }
        if error.isRetryable { return .retry(after: nil) }
        if case .refused(let status, let reason, let detail) = error {
            return .stop(SharingFailure(status: status, reason: reason.code, detail: detail))
        }
        return .stop(SharingFailure(status: 0, reason: "unreadable_answer"))
    }

    /// A page save's 409 and 404, if that is what it met.
    private func pageOutcome(of operation: OutboxOperation, failing error: SharingError) -> Outcome? {
        guard let pageID = operation.pageID, let collectionID = operation.collectionID,
              let page = library.collection(collectionID)?.pages.first(where: { $0.id == pageID }) else { return nil }
        switch error {
        case .refused(_, .versionConflict(let current), _):
            // An own page has one author: their newest save wins.
            guard page.mode == .together else {
                updatePage(pageID, in: collectionID) { $0.version = current }
                return .retry(after: nil)
            }
            // Merged three times, and someone saved first each time
            // (`sendTogether`): it waits, and tries (and merges) again.
            if let index = library.outbox.firstIndex(where: { $0.id == operation.id }) {
                update { $0.outbox[index].conflicted = true }
            }
            return .retry(after: nil)
        case .refused(404, _, _) where operation.isPageSave && page.version > 0:
            // A page the server had is gone (deleted, or purged): it is not
            // made again (api #175 answers 404, ios #340). A new page's 404
            // is its collection's, and stops as before.
            pageGone(pageID, in: collectionID)
            return .done
        default:
            return nil
        }
    }

    private func finish(_ operation: OutboxOperation, _ outcome: Outcome) {
        // Wiped or discarded while it was out: nothing to record.
        guard let index = library.outbox.firstIndex(where: { $0.id == operation.id }) else { return }
        switch outcome {
        case .paused:
            return
        case .done:
            update { $0.outbox.remove(at: index) }
        case .retry(let after):
            update {
                $0.outbox[index].attempts += 1
                let wait = after.map { min($0, 3600) } ?? Self.backoff(attempts: $0.outbox[index].attempts)
                $0.outbox[index].notBefore = now().addingTimeInterval(wait)
            }
        case .stop(let failure):
            update { $0.outbox[index].failure = failure }
        }
        guard let pageID = operation.pageID, let collectionID = operation.collectionID else { return }
        let waiting = library.outbox.filter { $0.pageID == pageID }
        let failure = waiting.compactMap(\.failure).first
        updatePage(pageID, in: collectionID) {
            $0.status = failure.map { .failed(reason: $0.reason) } ?? (waiting.isEmpty ? .synced : .pending)
        }
    }

    private func perform(_ operation: OutboxOperation) async throws {
        guard let collectionID = operation.collectionID else {
            if case .setProfile(let name) = operation.kind { _ = try await api.setProfile(displayName: name) }
            return
        }
        switch operation.kind {
        case .createCollection(let title), .renameCollection(let title):
            _ = try await api.putCollection(collectionID, title: title)
        case .deleteCollection:
            try await api.deleteCollection(collectionID)
        case .uploadAsset(let upload):
            try await sendFile(upload, in: collectionID)
        case .putPage(let pageID):
            try await sendPage(pageID, in: collectionID)
        case .deletePage(let pageID):
            try await api.deletePage(pageID, in: collectionID)
        case .setProfile(let name):
            _ = try await api.setProfile(displayName: name)
        case .leave, .setRole, .removeMember, .transferOwner:
            try await changeMembers(operation.kind, in: collectionID)
        }
    }

    /// The page as the store holds it now, on the version it was based on.
    /// A page made together merges on a 409 (`sendTogether`), a new one
    /// too: the reply to its first save may have been lost.
    private func sendPage(_ pageID: UUID, in collectionID: UUID) async throws {
        // Deleted here since: nothing to send.
        guard let page = library.collection(collectionID)?.pages.first(where: { $0.id == pageID }) else { return }
        if page.mode == .together { return try await sendTogether(pageID, in: collectionID) }
        let save = PageSave(baseVersion: page.version, mode: page.mode, doc: page.doc,
                            snapshotAssetID: page.snapshotAssetID, snapshotStale: page.snapshotStale)
        let saved = try await api.putPage(pageID, in: collectionID, save: save)
        updatePage(pageID, in: collectionID) {
            $0.version = max($0.version, saved.version)
            $0.lastSeenVersion = max($0.lastSeenVersion, saved.version)
        }
    }

    private func changeMembers(_ kind: OutboxOperation.Kind, in collectionID: UUID) async throws {
        switch kind {
        case .leave:
            guard let me = accountID() else { throw SharingError.signedOut }
            try await api.removeMember(me, from: collectionID)
        case .setRole(let userID, let role):
            _ = try await api.setRole(role, of: userID, in: collectionID)
        case .removeMember(let userID):
            try await api.removeMember(userID, from: collectionID)
        case .transferOwner(let userID):
            try await api.transferOwner(of: collectionID, to: userID)
        default:
            break
        }
    }

    /// Registers the file, then PUTs its bytes to storage unless the
    /// server has them already.
    func sendFile(_ upload: SharedAssetUpload, in collectionID: UUID) async throws {
        guard let data = try? Data(contentsOf: store.mediaURL(upload.fileName)) else {
            throw SharingError.refused(status: 0, reason: .other("file_missing"), detail: upload.fileName)
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let registration = AssetRegistration(assetID: upload.assetID, pageID: upload.pageID, kind: upload.kind,
                                             contentType: upload.contentType, byteSize: data.count, sha256: digest)
        if case .upload(let target) = try await api.registerAsset(registration, in: collectionID) {
            try await api.upload(data, to: target)
        }
    }

    /// Wakes the outbox when the earliest retry is due.
    private func scheduleWake() {
        wake?.cancel()
        wake = nil
        guard runsOnItsOwn,
              let due = library.outbox.filter({ $0.failure == nil }).compactMap(\.notBefore).min() else { return }
        let delay = due.timeIntervalSince(now())
        wake = Task { [weak self, sleep] in
            guard (try? await sleep(delay)) != nil else { return }
            await self?.drain()
        }
    }
}

/// `nextDue`'s bookkeeping, read oldest first: what the operations so far
/// hold back from the ones after them.
private struct OutboxOrder {
    /// Collections with an operation still waiting ("profile" for the
    /// account's own).
    private var waiting = Set<String>()
    /// Collections where one about the collection waits: nothing after it
    /// goes there.
    private var held = Set<String>()
    private var busyPages = Set<UUID>()
    private var stoppedCollections = Set<UUID>()
    private var stoppedPages = Set<UUID>()

    /// Whether `operation` goes once it is due, after the ones read before
    /// it; it then holds back what it should from the ones after it.
    mutating func admits(_ operation: OutboxOperation) -> Bool {
        if operation.failure != nil {
            if operation.isCollectionWide, let id = operation.collectionID { stoppedCollections.insert(id) }
            if let page = operation.pageID { stoppedPages.insert(page) }
            return false
        }
        if let id = operation.collectionID, stoppedCollections.contains(id) { return false }
        if let page = operation.pageID, stoppedPages.contains(page) { return false }
        let lane = operation.collectionID?.uuidString ?? "profile"
        guard !held.contains(lane) else { return false }
        guard let page = operation.pageID else {
            held.insert(lane)
            return waiting.insert(lane).inserted
        }
        waiting.insert(lane)
        return busyPages.insert(page).inserted
    }
}
