import Foundation
import Observation

/// Shared collections on this phone (ios #316): the shared store and the
/// outbox that sends every write. The sync that pulls everyone else's
/// comes next. Nothing here is on screen or made by the app yet (IOS-2
/// and IOS-4 add the screens).
@MainActor
@Observable
public final class SharingEngine {
    public private(set) var library: SharedLibrary

    @ObservationIgnored let store: SharedStore
    @ObservationIgnored let api: SharingAPI
    /// The signed-in user's id; nil signed out, and nothing is sent.
    @ObservationIgnored let accountID: @MainActor () -> String?
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let sleep: @Sendable (TimeInterval) async throws -> Void
    /// Sends by itself. Off in tests, which call `drain()`.
    @ObservationIgnored let runsOnItsOwn: Bool
    @ObservationIgnored var draining = false
    /// The operation being sent: a new save of its page is queued again.
    @ObservationIgnored var inFlight: UUID?
    @ObservationIgnored var wake: Task<Void, Never>?

    public init(store: SharedStore, api: SharingAPI, accountID: @escaping @MainActor () -> String?,
                now: @escaping () -> Date = Date.init,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
                    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                },
                runsOnItsOwn: Bool = true) {
        self.store = store
        self.api = api
        self.accountID = accountID
        self.now = now
        self.sleep = sleep
        self.runsOnItsOwn = runsOnItsOwn
        library = store.load()
    }

    /// Changes the library and writes it at once: the outbox survives a
    /// relaunch from the moment an operation is queued.
    func update(_ change: (inout SharedLibrary) -> Void) {
        change(&library)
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
        update {
            if $0.accountID == nil { $0.accountID = accountID() }
            $0.outbox.append(operation)
        }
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

    /// A stopped operation, given up.
    public func discard(_ operationID: UUID) {
        update { $0.outbox.removeAll { $0.id == operationID } }
        kick()
    }
}
