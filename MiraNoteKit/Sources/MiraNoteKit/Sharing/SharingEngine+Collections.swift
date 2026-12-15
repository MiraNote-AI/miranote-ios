import Foundation

/// Making and running a shared collection (ios #317, design.md 1.1 and 3):
/// the name others see, create and rename through the outbox, the invite
/// links, and what to do when the server refuses a create or a rename.
extension SharingEngine {
    // MARK: The name others see

    /// The first share asks "How should others see you?" until a name was
    /// given on this phone (since the last sign-in).
    public var needsDisplayName: Bool { library.displayName == nil }

    /// Sets the name others see: at once when the server answers, else
    /// through the outbox (offline, or the server failed). A name the
    /// server would refuse throws `invalid_name` and changes nothing.
    public func setDisplayName(_ raw: String) async throws {
        guard let name = SharedNaming.displayName(raw) else {
            throw SharingError.refused(status: 422, reason: .invalidName, detail: nil)
        }
        let started = generation
        do {
            _ = try await api.setProfile(displayName: name)
        } catch {
            let failure = SharingError(error)
            guard failure.isRetryable else { throw failure }
            guard generation == started else { return }
            enqueue(.setProfile(displayName: name), in: nil)
        }
        guard generation == started else { return }
        update { $0.displayName = name }
    }

    // MARK: Create and rename

    /// A new shared collection named `raw`, owned here: on Home at once,
    /// made on the server by the outbox. Throws `invalid_title` for a name
    /// the server would refuse, and `signedOut` signed out.
    @discardableResult
    public func createCollection(named raw: String) throws -> UUID {
        guard let title = SharedNaming.title(raw) else {
            throw SharingError.refused(status: 422, reason: .invalidTitle, detail: nil)
        }
        guard let id = createCollection(title: title) else { throw SharingError.signedOut }
        return id
    }

    /// The owner's rename: the title changes here at once and the outbox
    /// sends it. A create or rename still waiting (not being sent) takes
    /// the new title instead of a second operation.
    public func rename(_ collectionID: UUID, to raw: String) throws {
        guard let title = SharedNaming.title(raw) else {
            throw SharingError.refused(status: 422, reason: .invalidTitle, detail: nil)
        }
        guard let collection = library.collection(collectionID) else {
            throw SharingError.refused(status: 404, reason: .notFound, detail: nil)
        }
        guard collection.role == .owner else {
            throw SharingError.refused(status: 403, reason: .forbiddenRole, detail: nil)
        }
        guard title != collection.title,
              let index = library.collections.firstIndex(where: { $0.id == collectionID }) else { return }
        let waiting = library.outbox.firstIndex {
            $0.collectionID == collectionID && $0.failure == nil && $0.id != inFlight && $0.carriesTitle
        }
        update {
            $0.collections[index].title = title
            if let waiting {
                $0.outbox[waiting].kind = $0.outbox[waiting].isCreate
                    ? .createCollection(title: title) : .renameCollection(title: title)
            }
        }
        if waiting == nil { enqueue(.renameCollection(title: title), in: collectionID) }
    }

    /// A create or rename of this collection waits in the outbox: the
    /// sync keeps the title made here.
    func hasWaitingTitle(_ collectionID: UUID) -> Bool {
        library.outbox.contains { $0.collectionID == collectionID && $0.carriesTitle }
    }

    // MARK: Invite links

    /// The collection's live invite link for `role`: `.editor` is "Can add
    /// pages", `.viewer` "Can view" (design.md 1.1). The server makes one
    /// when first asked, for 14 days (Q14); `reset` (the owner's) makes a
    /// new one and the old stops working (Q5). It needs the network. A
    /// collection whose create still waits in the outbox is made first,
    /// with the same PUT the outbox would send.
    public func inviteLink(for collectionID: UUID, role: SharedRole, reset: Bool = false) async throws -> SharedLink {
        if let create = library.outbox.first(where: { $0.collectionID == collectionID && $0.isCreate }) {
            if let failure = create.failure {
                throw SharingError.refused(status: failure.status,
                                           reason: SharingReason(status: failure.status,
                                                                 body: ["reason": failure.reason]),
                                           detail: failure.detail)
            }
            guard case .createCollection(let title) = create.kind else { throw SharingError.decoding }
            _ = try await api.putCollection(collectionID, title: title)
            // Made: the outbox need not send it again, unless it changed or
            // is going right now.
            if create.id != inFlight, library.outbox.first(where: { $0.id == create.id }) == create {
                update { $0.outbox.removeAll { $0.id == create.id } }
            }
        }
        let started = generation
        do {
            return try await api.link(for: collectionID, role: role, reset: reset)
        } catch {
            let failure = SharingError(error)
            if generation == started, case .refused(403, .notMember, _) = failure { drop(collectionID, why: .removed) }
            throw failure
        }
    }

    // MARK: Refused creates and renames

    /// Creates and renames the server refused for good (a full
    /// `collection_limit`, say): Home says so, then gives them up.
    public var refusedTitles: [OutboxOperation] {
        library.outbox.filter { $0.failure != nil && $0.carriesTitle }
    }

    /// Gives up a refused create or rename. A collection never made on the
    /// server leaves this phone; a refused rename takes the server's title
    /// back at the next pull. A refused leave, delete or member change: see
    /// `giveUpMemberChange` (ios #321).
    public func giveUp(_ operationID: UUID) async {
        guard let operation = library.outbox.first(where: { $0.id == operationID }),
              let collectionID = operation.collectionID else { return }
        if operation.isCreate {
            drop(collectionID, why: .left)
            return
        }
        if operation.isMemberChange {
            await giveUpMemberChange(operation, in: collectionID)
            return
        }
        await discard(operationID)
        await pull(.refresh)
    }
}

extension OutboxOperation {
    var isCreate: Bool {
        if case .createCollection = kind { return true }
        return false
    }

    /// A create or rename: it carries the collection's title.
    var carriesTitle: Bool {
        switch kind {
        case .createCollection, .renameCollection: return true
        default: return false
        }
    }
}
