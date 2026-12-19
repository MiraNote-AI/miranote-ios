import Foundation

/// Leaving, removing people, roles, ownership and deleting (ios #321,
/// design.md 1.7, 3 and 9.2). Each call changes this phone at once and
/// queues its operation; the outbox sends it in order. A person's pages
/// leave with them on the server (api #177); v0 has no pages made together
/// (ios #239). A refusal stops the operation, and Home says why
/// (`refusedChanges`, then `giveUp`).
extension SharingEngine {
    // MARK: Leave and delete

    /// An editor or viewer leaves (route 7): the collection leaves this
    /// phone at once, with its files and its waiting writes. The owner
    /// hands it over first (`leave(_:handingOverTo:)`) or deletes it.
    public func leave(_ collectionID: UUID) throws {
        let collection = try held(collectionID)
        guard collection.role != .owner else { throw refusal(409, .ownerMustTransfer) }
        depart(collection, queuing: [.leave])
    }

    /// The owner leaves: `newOwner`, an editor, becomes the owner, then the
    /// writer leaves as an editor (routes 8 then 7), queued in that order.
    /// A refused handover holds back the leave.
    public func leave(_ collectionID: UUID, handingOverTo newOwner: String) throws {
        let collection = try owned(collectionID)
        guard collection.members.first(where: { $0.userID == newOwner })?.role == .editor,
              newOwner != accountID() else { throw refusal(409, .notAnEditor) }
        depart(collection, queuing: [.transferOwner(userID: newOwner), .leave])
    }

    /// Delete for everyone (route 4): the collection leaves this phone at
    /// once. One the server never had just goes: its create never went, or
    /// the server refused it. A create that went and failed on the network
    /// may have been made there, so the delete is sent (a 404 is done).
    public func deleteCollection(_ collectionID: UUID) throws {
        let collection = try owned(collectionID)
        let neverMade = library.outbox.contains {
            $0.collectionID == collectionID && $0.isCreate && $0.id != inFlight
                && ($0.attempts == 0 || $0.failure != nil)
        }
        depart(collection, queuing: neverMade ? [] : [.deleteCollection])
    }

    /// The collection leaves this phone as the writer's own doing (no
    /// notice), then `operations` are queued naming its title. A pull
    /// does not bring it back while one of them waits.
    private func depart(_ collection: SharedCollection, queuing operations: [OutboxOperation.Kind]) {
        drop(collection.id, why: .left)
        guard !operations.isEmpty else { return }
        let queued = operations.map { OutboxOperation(collectionID: collection.id, kind: $0, title: collection.title) }
        update { $0.outbox += queued }
        kick()
    }

    // MARK: Members (the owner's)

    /// Editor to viewer and back (route 6). A change still waiting for the
    /// same person takes the new role instead of a second operation.
    public func setRole(_ role: SharedRole, of userID: String, in collectionID: UUID) throws {
        guard role != .owner else { throw refusal(422, .other("invalid_role")) }
        try changeMember(.setRole(userID: userID, role: role), in: collectionID)
    }

    /// Removes someone (route 7): they leave the members list at once, and
    /// their own pages leave the collection with them (api #177).
    public func removeMember(_ userID: String, from collectionID: UUID) throws {
        try changeMember(.removeMember(userID: userID), in: collectionID)
        guard let index = library.collections.firstIndex(where: { $0.id == collectionID }) else { return }
        let theirs = library.collections[index].pages.filter { $0.author == userID && $0.mode == .own }
        guard !theirs.isEmpty else { return }
        let ids = Set(theirs.map(\.id))
        update {
            $0.collections[index].pages.removeAll { ids.contains($0.id) }
            $0.forgetOrigins { $0.collectionID == collectionID && ids.contains($0.pageID) }
        }
        forgetUnused(Set(theirs.flatMap(Self.files)))
    }

    /// Hands the collection to an editor (route 8): they become the owner
    /// and the writer an editor.
    public func makeOwner(_ userID: String, of collectionID: UUID) throws {
        let collection = try owned(collectionID)
        guard collection.members.first(where: { $0.userID == userID })?.role == .editor else {
            throw refusal(409, .notAnEditor)
        }
        try changeMember(.transferOwner(userID: userID), in: collectionID)
    }

    private func changeMember(_ kind: OutboxOperation.Kind, in collectionID: UUID) throws {
        let collection = try owned(collectionID)
        guard let target = kind.memberID, target != accountID(),
              collection.members.contains(where: { $0.userID == target }),
              let index = library.collections.firstIndex(where: { $0.id == collectionID }) else {
            throw refusal(404, .notFound)
        }
        let waiting = library.outbox.firstIndex {
            guard $0.collectionID == collectionID, $0.failure == nil, $0.id != inFlight, $0.memberID == target,
                  case .setRole = $0.kind, case .setRole = kind else { return false }
            return true
        }
        update {
            Self.applyMemberChange(kind, to: &$0.collections[index])
            if let waiting {
                $0.outbox[waiting].kind = kind
            } else {
                $0.outbox.append(OutboxOperation(collectionID: collectionID, kind: kind, title: collection.title))
            }
        }
        kick()
    }

    /// The members as a change made here leaves them; a pull applies the
    /// waiting ones again over the server's list.
    static func applyMemberChange(_ kind: OutboxOperation.Kind, to collection: inout SharedCollection) {
        switch kind {
        case .setRole(let userID, let role):
            if let index = collection.members.firstIndex(where: { $0.userID == userID }) {
                collection.members[index].role = role
            }
        case .removeMember(let userID):
            collection.members.removeAll { $0.userID == userID }
        case .transferOwner(let userID):
            for index in collection.members.indices where collection.members[index].role == .owner {
                collection.members[index].role = .editor
            }
            if let index = collection.members.firstIndex(where: { $0.userID == userID }) {
                collection.members[index].role = .owner
            }
            collection.ownerID = userID
            if collection.role == .owner { collection.role = .editor }
        default:
            break
        }
    }

    // MARK: Pages

    /// Who may delete a page for everyone (design.md 1.7, api #175 route
    /// 15): the owner, any page; its author (an own page) or creator (a
    /// page made together, ios #345) while they can add (owner or editor).
    public func canDelete(_ page: SharedPage, in collection: SharedCollection) -> Bool {
        if collection.role == .owner { return true }
        return collection.role.canAdd && page.author == accountID()
    }

    /// Delete for everyone (route 15): the page leaves this phone at once
    /// with its waiting writes, the origin that names it, and the writer's
    /// draft of it (ios #350).
    public func deletePage(_ pageID: UUID, in collectionID: UUID) throws {
        guard let collection = library.collection(collectionID),
              let page = collection.pages.first(where: { $0.id == pageID }) else { throw refusal(404, .notFound) }
        guard canDelete(page, in: collection) else { throw refusal(403, .forbiddenRole) }
        removePage(pageID, in: collectionID)
    }

    /// A refused page sent again from the start (its card's Try again):
    /// every stopped operation of it goes again.
    public func retryPage(_ pageID: UUID, in collectionID: UUID) {
        let stopped = library.outbox.filter {
            $0.collectionID == collectionID && $0.pageID == pageID && $0.failure != nil
        }
        guard !stopped.isEmpty else { return }
        for operation in stopped { retry(operation.id) }
        updatePage(pageID, in: collectionID) { $0.status = .pending }
    }

    // MARK: Refusals

    /// Collection changes the server refused for good: a create or rename,
    /// a leave or delete, a role change, removal or handover. Home says
    /// why, then gives them up.
    public var refusedChanges: [OutboxOperation] {
        library.outbox.filter { $0.failure != nil && $0.isCollectionChange }
    }

    /// Gives up a refused leave, delete or member change: the phone takes
    /// the server's word again. A collection that left at once comes back
    /// (with the leave queued after a refused handover); a member change
    /// is undone by reading the collection from the start.
    func giveUpMemberChange(_ operation: OutboxOperation, in collectionID: UUID) async {
        if library.collection(collectionID) == nil {
            update { $0.outbox.removeAll { $0.collectionID == collectionID } }
            await pull(.joined)
            return
        }
        update {
            $0.outbox.removeAll { $0.id == operation.id }
            if let index = $0.collections.firstIndex(where: { $0.id == collectionID }) {
                $0.collections[index].cursor = 0
            }
        }
        await pull(.refresh)
    }

    // MARK: Checks

    private func held(_ collectionID: UUID) throws -> SharedCollection {
        guard let collection = library.collection(collectionID) else { throw refusal(404, .notFound) }
        return collection
    }

    private func owned(_ collectionID: UUID) throws -> SharedCollection {
        let collection = try held(collectionID)
        guard collection.role == .owner else { throw refusal(403, .forbiddenRole) }
        return collection
    }

    private func refusal(_ status: Int, _ reason: SharingReason) -> SharingError {
        .refused(status: status, reason: reason, detail: nil)
    }
}

extension OutboxOperation {
    /// Leaving, deleting, or changing someone's membership.
    var isMemberChange: Bool {
        switch kind {
        case .leave, .deleteCollection, .setRole, .removeMember, .transferOwner: return true
        default: return false
        }
    }

    /// About the collection itself rather than a page or the profile.
    var isCollectionChange: Bool { carriesTitle || isMemberChange }
}
