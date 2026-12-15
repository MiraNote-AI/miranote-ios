import Foundation

/// Reports and blocks (design.md 11, api #187 routes 19 and 20, ios #322).
/// Direct calls, not outbox operations: the writer waits for the answer,
/// and tries again when it fails. Each throws a `SharingError`.
extension SharingEngine {
    /// Sends a report (route 19) and returns its id. Signed out, nothing
    /// is sent.
    @discardableResult
    public func report(_ report: SharedReport) async throws -> UUID {
        guard accountID() != nil else { throw SharingError.signedOut }
        do {
            return try await api.report(report)
        } catch {
            throw SharingError(error)
        }
    }

    /// Blocks `userID` (route 20). Once the server agrees, at once: they
    /// join the blocked set, so their pages and elements are hidden
    /// everywhere; in each collection the writer owns they leave the
    /// members list with their own pages, as `removeMember` does, but
    /// nothing is queued (the server removed them). Then a pull.
    public func block(_ userID: String) async throws {
        guard accountID() != nil else { throw SharingError.signedOut }
        let started = generation
        do {
            try await api.block(userID)
        } catch {
            throw SharingError(error)
        }
        guard generation == started else { return }
        blockEdits += 1
        var files = Set<String>()
        update {
            $0.blockedUserIDs.insert(userID)
            for index in $0.collections.indices where $0.collections[index].role == .owner {
                let collection = $0.collections[index]
                guard collection.members.contains(where: { $0.userID == userID && $0.role != .owner }) else {
                    continue
                }
                Self.applyMemberChange(.removeMember(userID: userID), to: &$0.collections[index])
                let theirs = collection.pages.filter { $0.author == userID && $0.mode == .own }
                let ids = Set(theirs.map(\.id))
                $0.collections[index].pages.removeAll { ids.contains($0.id) }
                $0.forgetOrigins { $0.collectionID == collection.id && ids.contains($0.pageID) }
                files.formUnion(theirs.flatMap(Self.files))
                // A role change or handover for them still waiting would
                // let them back in (route 6 on a removed member).
                $0.outbox.removeAll {
                    $0.collectionID == collection.id && $0.memberID == userID && $0.id != inFlight
                }
            }
        }
        forgetUnused(files)
        await pull(.refresh)
    }

    /// Unblocks `userID` (route 20): their pages show again where this
    /// phone still has them, then a pull. Someone the block removed from
    /// the writer's own collections stays out, as on the server.
    public func unblock(_ userID: String) async throws {
        guard accountID() != nil else { throw SharingError.signedOut }
        let started = generation
        do {
            try await api.unblock(userID)
        } catch {
            throw SharingError(error)
        }
        guard generation == started else { return }
        blockEdits += 1
        update { $0.blockedUserIDs.remove(userID) }
        await pull(.refresh)
    }

    /// Settings > Blocked people (route 20's list), newest first.
    public func blockedPeople() async throws -> [BlockedUser] {
        guard accountID() != nil else { throw SharingError.signedOut }
        do {
            return try await api.blocks()
        } catch {
            throw SharingError(error)
        }
    }
}
