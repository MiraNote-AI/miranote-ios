import Foundation
import Observation

/// Shared collections on this phone (ios #316): the shared store, the
/// outbox that sends every write, and the sync that pulls everyone
/// else's. Nothing here is on screen yet (IOS-2 and IOS-4 add the
/// screens). While the account is in no shared collection, it makes no
/// call at all (the database sleeps when idle, api #169).
@MainActor
@Observable
public final class SharingEngine {
    public internal(set) var library: SharedLibrary

    @ObservationIgnored let store: SharedStore
    @ObservationIgnored let api: SharingAPI
    /// The signed-in user's id; nil signed out, and nothing is sent.
    @ObservationIgnored let accountID: @MainActor () -> String?
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let sleep: @Sendable (TimeInterval) async throws -> Void
    /// On Wi-Fi (not expensive, not constrained): every file comes down,
    /// not only snapshots and the pages opened.
    @ObservationIgnored let unmetered: @MainActor () -> Bool
    /// Sends and pulls by itself. Off in tests, which call `drain()` and
    /// `pull(_:)`.
    @ObservationIgnored let runsOnItsOwn: Bool
    @ObservationIgnored var draining = false
    /// The operation being sent: a new save of its page is queued again.
    @ObservationIgnored var inFlight: UUID?
    @ObservationIgnored var wake: Task<Void, Never>?
    /// Bumped by a wipe: work started before it records nothing.
    @ObservationIgnored var generation = 0
    @ObservationIgnored var syncing = false
    /// A pull asked for while one was out: it runs once more after.
    @ObservationIgnored var pullAgain = false
    @ObservationIgnored var lastPull: Date?
    /// The server's `Retry-After`: no pull before it.
    @ObservationIgnored var pullNotBefore: Date?
    @ObservationIgnored var watching: Task<Void, Never>?
    /// What is on screen, for the on-screen pulls (`SharingEngine+Watch`):
    /// the collection shown, the page open in the reader, and whether the
    /// app is in front.
    @ObservationIgnored var watchedCollection: UUID?
    @ObservationIgnored var readerPage: (page: UUID, collection: UUID)?
    @ObservationIgnored var inFront = true
    /// Who is editing which page, by collection, as the last sync said
    /// (design.md 2.3), each `until` on this phone's clock. In memory
    /// only: a row lasts 45 s.
    public internal(set) var editing: [UUID: [SharedEditing]] = [:]
    /// Files being fetched now: not asked for twice.
    @ObservationIgnored var downloading = Set<String>()
    /// Bumped by each block and unblock made here: a sync answer asked
    /// for before one does not undo it (ios #322).
    @ObservationIgnored var blockEdits = 0
    /// The editor open on a page made together (ios #340): pulled for
    /// every 10 s, its files kept, and the writer's presence sent.
    @ObservationIgnored var openEdit: SharedEditOpening?
    @ObservationIgnored var presence: SharedPresenceSender?
    /// Saves of pages made together that merged someone else's, for the
    /// toast (design.md 5.3). In memory only.
    public internal(set) var mergeNotices: [SharedMergeNotice] = []
    /// Drafts a delete made here took with their page (ios #350), for the
    /// app to forget the files the editor added to them, which are in the
    /// journal's folders (`takeDroppedDrafts`). In memory only.
    public internal(set) var droppedDrafts: [Memory] = []
    /// Who else saved, per page, over the merges of a save not yet up
    /// ("" when the server did not say).
    @ObservationIgnored var mergedSavers: [UUID: [String]] = [:]
    /// Draws a page as a JPEG for its snapshot (the app's export
    /// renderer), after a merge (design.md 2.2). Nil: no snapshot is drawn,
    /// and the old one is sent as stale.
    @ObservationIgnored public var snapshots: (@MainActor (Memory) -> Data?)?

    public init(store: SharedStore, api: SharingAPI, accountID: @escaping @MainActor () -> String?,
                now: @escaping () -> Date = Date.init,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
                    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                },
                unmetered: @escaping @MainActor () -> Bool = { false },
                runsOnItsOwn: Bool = true) {
        self.store = store
        self.api = api
        self.accountID = accountID
        self.now = now
        self.sleep = sleep
        self.unmetered = unmetered
        self.runsOnItsOwn = runsOnItsOwn
        library = store.load()
        wipeIfNotTheSignedInAccount()
    }

    /// Changes the library and writes it at once: the outbox survives a
    /// relaunch from the moment an operation is queued. A library holding
    /// anything belongs to the account signed in when it first did.
    func update(_ change: (inout SharedLibrary) -> Void) {
        change(&library)
        if library.accountID == nil,
           !library.collections.isEmpty || !library.outbox.isEmpty || library.displayName != nil
            || !library.blockedUserIDs.isEmpty {
            library.accountID = accountID()
        }
        store.save(library)
    }

    func updatePage(_ pageID: UUID, in collectionID: UUID, _ change: (inout SharedPage) -> Void) {
        guard let index = library.collections.firstIndex(where: { $0.id == collectionID }),
              let pageIndex = library.collections[index].pages.firstIndex(where: { $0.id == pageID }) else { return }
        update { change(&$0.collections[index].pages[pageIndex]) }
    }

    // MARK: - Writes

    /// A new collection, owned here, made on the server by the outbox.
    @discardableResult
    public func createCollection(title: String) -> UUID? {
        guard let me = accountID() else { return nil }
        let id = UUID()
        update {
            $0.collections.append(SharedCollection(id: id, title: title, ownerID: me, role: .owner,
                                                   members: [SharedMember(userID: me, role: .owner)]))
        }
        enqueue(.createCollection(title: title), in: id)
        return id
    }

    /// A page saved here (design.md 5.2): its new files go first, then the
    /// page. The files must already be in `Shared/media`.
    public func savePage(_ page: SharedPage, newFiles: [SharedAssetUpload] = [], in collectionID: UUID) {
        guard let index = library.collections.firstIndex(where: { $0.id == collectionID }) else { return }
        update {
            var saved = page
            saved.status = .pending
            if let old = $0.collections[index].pages.firstIndex(where: { $0.id == page.id }) {
                saved.version = $0.collections[index].pages[old].version
                $0.collections[index].pages[old] = saved
            } else {
                $0.collections[index].pages.append(saved)
            }
        }
        for file in newFiles { enqueue(.uploadAsset(file), in: collectionID) }
        enqueue(.putPage(pageID: page.id), in: collectionID)
    }

    /// Queues a write. A page save already waiting (not yet sent) is not
    /// queued twice: it sends the page as it is when it goes.
    public func enqueue(_ kind: OutboxOperation.Kind, in collectionID: UUID?) {
        let operation = OutboxOperation(collectionID: collectionID, kind: kind)
        if case .putPage = kind, library.outbox.contains(where: {
            $0.kind == kind && $0.collectionID == collectionID && $0.failure == nil && $0.id != inFlight
        }) { return }
        update { $0.outbox.append(operation) }
        if let pageID = operation.pageID, let collectionID {
            updatePage(pageID, in: collectionID) { $0.status = .pending }
        }
        kick()
    }

    /// A stopped operation, sent again from the start.
    public func retry(_ operationID: UUID) {
        guard let index = library.outbox.firstIndex(where: { $0.id == operationID }) else { return }
        update {
            $0.outbox[index].failure = nil
            $0.outbox[index].attempts = 0
            $0.outbox[index].notBefore = nil
        }
        kick()
    }

    /// A stopped operation, given up. A page with nothing else waiting
    /// takes the server's copy again (or goes, if the server has none):
    /// the sync passed over it while the save waited.
    public func discard(_ operationID: UUID) async {
        guard let operation = library.outbox.first(where: { $0.id == operationID }) else { return }
        update { $0.outbox.removeAll { $0.id == operationID } }
        kick()
        guard let pageID = operation.pageID, let collectionID = operation.collectionID,
              !library.outbox.contains(where: { $0.pageID == pageID }) else { return }
        let started = generation
        do {
            let page = try await api.page(pageID, in: collectionID)
            guard generation == started else { return }
            applyServerCopy(page, in: collectionID, sameVersionToo: true)
        } catch {
            guard generation == started else { return }
            switch SharingError(error) {
            case .refused(404, _, _):
                applyServerCopy(SharedPageChange(id: pageID, seq: 0, deleted: true), in: collectionID)
            case .refused(403, .notMember, _):
                drop(collectionID, why: .removed)
            default:
                break
            }
        }
    }
}
