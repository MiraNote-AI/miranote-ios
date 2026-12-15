import Foundation

// MARK: - Reports and blocks (routes 19 and 20, api #187 and #188)

extension FakeSharingAPI {
    /// The reports one user may store in a day.
    public static let reportsPerDay = 20

    /// As api #178's `writer`: a suspended caller's write is refused
    /// before anything else is checked.
    func writer() throws {
        if suspended { throw refuse(403, .suspended) }
    }

    /// As api #187 and #188, its checks in its order: the note; a
    /// collection id or a link token (neither: 422); an unknown collection
    /// (404); the reporter, a member or anyone holding a working link of
    /// it (else 403 `not_member`; a link-only report takes the link's
    /// collection); the page and the person (404); 20 a day (429). Then
    /// it is stored.
    public func report(_ report: SharedReport) async throws -> UUID {
        try await record("POST report")
        var stored = report
        stored.note = try report.note.flatMap(checkNote)
        let linked = report.linkToken.flatMap(workingLink)
        let collectionID: UUID
        switch (report.collectionID, report.linkToken) {
        case (let id?, _):
            guard collections[id] != nil else { throw refuse(404, .notFound) }
            collectionID = id
        case (nil, _?):
            guard let id = linked else { throw refuse(403, .notMember) }
            collectionID = id
        case (nil, nil):
            throw refuse(422, .other("invalid_request"))
        }
        let collection = collections[collectionID]!
        guard collection.members[me] != nil || linked == collectionID else { throw refuse(403, .notMember) }
        if let page = report.pageID, collection.pages[page] == nil { throw refuse(404, .notFound) }
        if let user = report.userID, !isAccount(user) { throw refuse(404, .notFound) }
        let day = now().addingTimeInterval(-24 * 3600)
        let today = reportTimes.filter { $0 > day }
        if today.count >= Self.reportsPerDay, let first = today.min() {
            throw SharingError.rateLimited(retryAfter: first.timeIntervalSince(day))
        }
        stored.collectionID = collectionID
        serverReports.append(stored)
        reportTimes.append(now())
        return UUID()
    }

    /// The note as api #187 keeps it: trimmed, line breaks and tabs kept,
    /// other control characters and more than 500 scalars refused, empty nil.
    private func checkNote(_ note: String) throws -> String? {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count <= SharedReport.noteLimit,
              !trimmed.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control && !["\n", "\r", "\t"].contains($0)
              }) else { throw refuse(422, .invalidNote) }
        return trimmed.isEmpty ? nil : trimmed
    }

    /// As api #187: oneself is 422, no such account 404. In each collection
    /// the caller owns where they are an editor or viewer, they are
    /// removed with their own pages, as the owner's remove does.
    public func block(_ userID: String) async throws {
        try await record("PUT block")
        guard userID != me else { throw refuse(422, .other("invalid_request")) }
        guard isAccount(userID) else { throw refuse(404, .notFound) }
        for (id, collection) in collections where collection.members[me] == .owner {
            guard let role = collection.members[userID], role != .owner else { continue }
            collections[id]?.members[userID] = nil
            collections[id]?.barred.insert(userID)
            _ = bump(id, page: nil)
            for page in collection.pages.values where page.authorID == userID && page.mode != .together {
                collections[id]?.pages[page.id] = nil
                _ = bump(id, page: page.id)
            }
        }
        if !blocked.contains(userID) { blocked.insert(userID, at: 0) }
    }

    /// 204, also with no block. Someone the block removed stays removed.
    public func unblock(_ userID: String) async throws {
        try await record("DELETE block")
        blocked.removeAll { $0 == userID }
    }

    public func blocks() async throws -> [BlockedUser] {
        try await record("GET blocks")
        return blocked.map { BlockedUser(userID: $0, displayName: names[$0]) }
    }

    /// An account the server knows: the caller, anyone with a name, or
    /// anyone in (or removed from) a collection.
    func isAccount(_ userID: String) -> Bool {
        userID == me || names[userID] != nil || blocked.contains(userID)
            || collections.values.contains { $0.members[userID] != nil || $0.barred.contains(userID) }
    }

    /// The caller blocked `userID` earlier (on this or another phone).
    public func serverBlock(_ userID: String) {
        if !blocked.contains(userID) { blocked.insert(userID, at: 0) }
    }

    /// Whom the caller blocked, newest first.
    public var serverBlocked: [String] { blocked }
}
