import Foundation

/// The pull (design.md 5.1): `POST /shared/sync` with a cursor per
/// collection, applied in `seq` order. Only while the account is in a
/// shared collection: with none, nothing is asked (api #169's database
/// sleeps when idle).
extension SharingEngine {
    /// What asks for a pull (design.md 5.1).
    public enum PullReason: Equatable, Sendable {
        /// The app came to the front.
        case foreground
        /// Home appeared: at most every 30 s.
        case home
        /// Pull to refresh.
        case refresh
        /// Every 15 s while a shared collection is on screen (`watch(_:)`).
        case collectionOnScreen
        /// Every 10 s while a page made together is open in the reader
        /// (`read(_:in:)`).
        case pageOnScreen
        /// Right after this phone's own write went.
        case afterWrite
        /// Just joined: in a collection, though this phone has none yet.
        case joined
    }

    static let homeInterval: TimeInterval = 30
    /// `has_more` rounds in one pull, at most.
    static let maxRounds = 50

    /// In at least one shared collection: the only time the app pulls.
    public var isSharing: Bool { !library.collections.isEmpty }

    /// Pulls if this reason may now: signed in, in a shared collection (or
    /// just joined), not before the server's `Retry-After`, and Home not
    /// within 30 s of the last pull. A pull asked for during one runs
    /// once more after it.
    public func pull(_ reason: PullReason) async {
        guard accountID() != nil, isSharing || reason == .joined else { return }
        let time = now()
        forgetEndedEditing()
        if let pullNotBefore, time < pullNotBefore { return }
        if reason == .home, let lastPull, time.timeIntervalSince(lastPull) < Self.homeInterval { return }
        guard !syncing else {
            pullAgain = true
            return
        }
        syncing = true
        repeat {
            pullAgain = false
            lastPull = now()
            await sync()
        } while pullAgain && isSharing && accountID() != nil && (pullNotBefore ?? .distantPast) <= now()
        syncing = false
        await downloadSnapshots()
        await downloadRest()
    }

    /// One sync, asking again while a collection has more. A collection
    /// made here and not yet on the server sends no cursor: the server
    /// would call it gone.
    func sync() async {
        let started = generation
        for _ in 0..<Self.maxRounds {
            let edits = blockEdits
            var cursors: [UUID: Int] = [:]
            for collection in library.collections where !isUnsent(collection.id) {
                cursors[collection.id] = collection.cursor
            }
            let answer: SyncAnswer
            do {
                answer = try await api.sync(cursors: cursors)
            } catch {
                if generation == started, case .rateLimited(let seconds) = SharingError(error) {
                    pullNotBefore = now().addingTimeInterval(min(seconds ?? Self.backoff(attempts: 1), 3600))
                }
                return
            }
            guard generation == started else { return }
            pullNotBefore = nil
            // The server's list of who the writer blocked replaces this
            // phone's, unless a block or unblock went since it was asked.
            if let blocked = answer.blockedUserIDs.map(Set.init), blocked != library.blockedUserIDs,
               blockEdits == edits {
                update { $0.blockedUserIDs = blocked }
            }
            for removal in answer.removed where !isUnsent(removal.id) {
                drop(removal.id, why: removal.why)
            }
            for remote in answer.collections {
                apply(remote)
            }
            applyEditing(answer)
            guard answer.collections.contains(where: \.hasMore) else { return }
        }
    }

    /// A collection made here whose create is still in the outbox.
    func isUnsent(_ collectionID: UUID) -> Bool {
        library.outbox.contains {
            guard $0.collectionID == collectionID, case .createCollection = $0.kind else { return false }
            return true
        }
    }

    /// One collection's changes. On a resync, pages the server no longer
    /// has go (unless a save of theirs waits here).
    private func apply(_ remote: SyncCollection) {
        // Left or deleted here, not yet sent: it is not coming back.
        if library.outbox.contains(where: {
            $0.collectionID == remote.id && ($0.kind == .leave || $0.kind == .deleteCollection)
        }) { return }
        // A rename made here and not yet sent keeps its title.
        let keepsTitle = hasWaitingTitle(remote.id)
        update {
            if let index = $0.collections.firstIndex(where: { $0.id == remote.id }) {
                if !keepsTitle { $0.collections[index].title = remote.title }
                $0.collections[index].ownerID = remote.ownerID
                $0.collections[index].coverPageID = remote.coverPageID
                $0.collections[index].role = remote.role
                if let members = remote.members { $0.collections[index].members = members }
                // Role changes, removals and a handover made here and not
                // yet sent stay as made (ios #321).
                for operation in $0.outbox where operation.collectionID == remote.id && operation.failure == nil {
                    Self.applyMemberChange(operation.kind, to: &$0.collections[index])
                }
            } else {
                $0.collections.append(SharedCollection(
                    id: remote.id, title: remote.title, ownerID: remote.ownerID, coverPageID: remote.coverPageID,
                    role: remote.role, members: remote.members ?? []))
            }
        }
        for change in remote.pages.sorted(by: { $0.seq < $1.seq }) {
            applyServerCopy(change, in: remote.id)
        }
        // Without `page_ids`, only a whole answer lists every page.
        let listed = remote.hasMore ? nil : remote.pages.filter { !$0.deleted }.map(\.id)
        if remote.resync, let kept = (remote.pageIDs ?? listed).map(Set.init),
           let collection = library.collection(remote.id) {
            for page in collection.pages where !kept.contains(page.id) {
                applyServerCopy(SharedPageChange(id: page.id, seq: remote.seq, deleted: true), in: remote.id)
            }
        }
        guard let index = library.collections.firstIndex(where: { $0.id == remote.id }) else { return }
        update { $0.collections[index].cursor = remote.seq }
    }

    /// The server's page, unless this phone has a save of it waiting (the
    /// outbox sends that), or already has this version or a newer one
    /// (`sameVersionToo`: a discarded save's own version, edited here).
    func applyServerCopy(_ change: SharedPageChange, in collectionID: UUID, sameVersionToo: Bool = false) {
        guard let index = library.collections.firstIndex(where: { $0.id == collectionID }),
              !library.outbox.contains(where: { $0.pageID == change.id }) else { return }
        let old = library.collections[index].pages.first { $0.id == change.id }
        let oldFiles = Set(old.map(Self.files) ?? [])
        if change.deleted {
            guard let old else { return }
            rescueEdits(of: old, in: library.collections[index])
            update {
                $0.collections[index].pages.removeAll { $0.id == change.id }
                $0.forgetOrigins { $0.collectionID == collectionID && $0.pageID == change.id }
            }
            forgetUnused(oldFiles)
            return
        }
        guard let version = change.version, let doc = change.doc,
              version > (old?.version ?? 0) || (sameVersionToo && version == old?.version) else { return }
        let author = change.authorID ?? old?.author ?? ""
        let page = SharedPage(
            id: change.id, mode: change.mode ?? old?.mode ?? .own, author: author, version: version, doc: doc,
            status: .synced, lastSeenVersion: author == accountID() ? version : old?.lastSeenVersion ?? 0,
            snapshotAssetID: change.snapshotAssetID, snapshotStale: change.snapshotStale, updatedBy: change.updatedBy)
        update {
            if let pageIndex = $0.collections[index].pages.firstIndex(where: { $0.id == change.id }) {
                $0.collections[index].pages[pageIndex] = page
            } else {
                $0.collections[index].pages.append(page)
            }
        }
        forgetUnused(oldFiles.subtracting(Self.files(page)))
    }

    /// The collection leaves this phone with its waiting writes, its
    /// copies' origins and its files. Removed or deleted by someone else,
    /// Home tells the writer once (`removals`); leaving, or deleting it
    /// themselves, is their own doing (`.left`).
    func drop(_ collectionID: UUID, why: SharedRemoval.Why) {
        guard let collection = library.collection(collectionID) else { return }
        // Edits of pages made together not yet up go to the journal, unless
        // the writer left: what they added leaves with them (design.md 1.7).
        if why != .left {
            for page in collection.pages { rescueEdits(of: page, in: collection) }
        }
        var files = Set(collection.pages.flatMap(Self.files))
        for operation in library.outbox where operation.collectionID == collectionID {
            if case .uploadAsset(let upload) = operation.kind { files.insert(upload.fileName) }
        }
        update {
            $0.collections.removeAll { $0.id == collectionID }
            $0.outbox.removeAll { $0.collectionID == collectionID }
            $0.forgetOrigins { $0.collectionID == collectionID }
            $0.drafts.removeAll { $0.collectionID == collectionID }
            if why != .left, !$0.removals.contains(where: { $0.collectionID == collectionID }) {
                $0.removals.append(SharedRemoval(collectionID: collectionID, title: collection.title, why: why,
                                                 ownerName: collection.name(of: collection.ownerID)))
            }
        }
        forgetUnused(files)
        if editing[collectionID] != nil { editing[collectionID] = nil }
        if library.collections.isEmpty { stopWatching() }
    }

    /// Every file a page names, its snapshot too.
    static func files(_ page: SharedPage) -> [String] {
        page.doc.fileNames + [page.snapshotFileName].compactMap { $0 }
    }

    /// Every file the shared store still names: a page (its snapshot too),
    /// a waiting upload, the open editor, a draft, or an edit kept for the
    /// journal.
    public var namedFiles: Set<String> {
        var used = Set(library.collections.flatMap { $0.pages.flatMap(Self.files) }).union(editFiles)
        for operation in library.outbox {
            if case .uploadAsset(let upload) = operation.kind { used.insert(upload.fileName) }
        }
        return used
    }

    /// Deletes the files nothing here names any more (`namedFiles`).
    func forgetUnused(_ fileNames: Set<String>) {
        guard !fileNames.isEmpty else { return }
        for name in fileNames.subtracting(namedFiles) { store.deleteMedia(name) }
    }
}
