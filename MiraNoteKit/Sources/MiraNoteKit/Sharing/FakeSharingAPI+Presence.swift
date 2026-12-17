import Foundation

/// Presence on the in-memory server, as api #175 route 16 and api #176's
/// sync keep it: a row per page and person, held 45 s by each `editing:
/// true` on the server's clock (`now`), deleted by `false`; a sync lists
/// each collection's rows still running, of members still in it, on
/// pages that still exist.
extension FakeSharingAPI {
    /// How long a row holds after its last `editing: true` (design.md 2.3).
    public static let presenceTTL: TimeInterval = 45

    /// Route 16, its checks in its order: a suspended writer (403); no
    /// such collection (404) or not in it (403 `not_member`); no such page
    /// in it (404). `true` needs the right to edit the page: a page made
    /// together, the owner or an editor; an own page, only its author,
    /// while owner or editor (else 403 `forbidden_role`). `false`, any
    /// member.
    public func setPresence(editing: Bool, page pageID: UUID, in collection: UUID) async throws {
        try await record("PUT presence")
        try writer()
        guard let found = collections[collection] else { throw refuse(404, .notFound) }
        guard let role = found.members[me] else { throw refuse(403, .notMember) }
        guard let page = found.pages[pageID] else { throw refuse(404, .notFound) }
        guard editing else {
            collections[collection]?.editing[pageID]?[me] = nil
            return
        }
        let mayEdit = role != .viewer && (page.mode == .together || page.authorID == me)
        guard mayEdit else { throw refuse(403, .forbiddenRole) }
        collections[collection]?.editing[pageID, default: [:]][me] = now().addingTimeInterval(Self.presenceTTL)
    }

    /// A collection's rows for a sync: still running, of members still
    /// in, on pages that still exist; by page, then person, as the server
    /// orders them.
    func editingRows(of collection: Collection) -> [SharedEditing] {
        let time = now()
        var rows: [SharedEditing] = []
        for (pageID, people) in collection.editing where collection.pages[pageID] != nil {
            for (userID, until) in people where until > time && collection.members[userID] != nil {
                rows.append(SharedEditing(pageID: pageID, userID: userID, until: until))
            }
        }
        return rows.sorted {
            ($0.pageID.uuidString.lowercased(), $0.userID) < ($1.pageID.uuidString.lowercased(), $1.userID)
        }
    }

    // MARK: Test helpers: another member's editor

    /// Another member's phone says they are editing the page: their row
    /// holds 45 s from now on the server's clock.
    public func serverSetEditing(_ userID: String, page pageID: UUID, in id: UUID) {
        collections[id]?.editing[pageID, default: [:]][userID] = now().addingTimeInterval(Self.presenceTTL)
    }

    /// Another member closed their editor.
    public func serverStopEditing(_ userID: String, page pageID: UUID, in id: UUID) {
        collections[id]?.editing[pageID]?[userID] = nil
    }

    /// Who the server holds as editing the page now (rows still running).
    public func serverEditors(of pageID: UUID, in id: UUID) -> [String] {
        let time = now()
        return (collections[id]?.editing[pageID] ?? [:]).filter { $0.value > time }.keys.sorted()
    }
}
