import Foundation

// MARK: - Opening a link and joining (routes 11 and 12, api #174)

extension FakeSharingAPI {
    /// As api #174 and #175: a valid link's invite, with the cover of the
    /// newest page that has a snapshot here. 404 for no such token; 410
    /// for an expired or reset link, or a deleted collection.
    public func linkInfo(token: String) async throws -> SharedLinkInfo {
        try await record("GET link")
        let (id, row) = try open(token)
        if let row, row.revoked { throw refuse(410, .linkRevoked) }
        if let row, row.expiresAt <= now() { throw refuse(410, .linkExpired) }
        let collection = collections[id]!
        let cover = collection.pages.values.filter { page in
            page.snapshotAssetID.map { assets[$0] != nil } ?? false
        }.max { $0.seq < $1.seq }?.snapshotAssetID
        let coverURL = cover.map { URL(string: "https://storage.miranote.test/get/\($0.uuidString)")! }
        return SharedLinkInfo(
            collection: .init(title: collection.title, ownerName: names[collection.ownerID],
                              memberCount: collection.members.count, pageCount: collection.pages.count,
                              coverURL: coverURL),
            role: row?.role ?? .editor, expiresAt: row?.expiresAt ?? now().addingTimeInterval(14 * 24 * 3600),
            member: collection.members[me] != nil)
    }

    /// As api #174, its checks in its order: a suspended caller; the
    /// token; a member already in keeps their role, through any link;
    /// an expired or reset link; removed or blocked; 10 members; no name
    /// (`profile_required`, or the sent `displayName` becomes it).
    /// `link(for:)`'s tokens join too, and a bare collection id (or
    /// `<id>:viewer`) as before.
    public func join(token: String, displayName: String?) async throws -> JoinAnswer {
        try await record("POST join")
        if suspended { throw refuse(403, .suspended) }
        let (id, row) = try open(token)
        let collection = collections[id]!
        if let role = collection.members[me] { return JoinAnswer(collectionID: id, role: role) }
        if let row, row.revoked { throw refuse(410, .linkRevoked) }
        if let row, row.expiresAt <= now() { throw refuse(410, .linkExpired) }
        if collection.barred.contains(me) { throw refuse(403, .cannotJoin) }
        if collection.members.count >= 10 { throw refuse(409, .collectionFull) }
        if names[me] == nil {
            guard let displayName else { throw refuse(409, .profileRequired) }
            guard let name = SharedNaming.displayName(displayName) else { throw refuse(422, .invalidName) }
            names[me] = name
        }
        let role = row?.role ?? (token.split(separator: ":").dropFirst().first == "viewer" ? .viewer : .editor)
        collections[id]?.members[me] = role
        collections[id]?.joined[me] = now()
        _ = bump(id, page: nil)
        return JoinAnswer(collectionID: id, role: role)
    }

    /// The collection a token opens, and its link when the server keeps one.
    private func open(_ token: String) throws -> (UUID, LinkRow?) {
        if let row = linkRows[token] {
            guard collections[row.collection] != nil else { throw refuse(410, .collectionDeleted) }
            return (row.collection, row)
        }
        guard let id = token.split(separator: ":").first.flatMap({ UUID(uuidString: String($0)) }),
              collections[id] != nil else { throw refuse(404, .notFound) }
        return (id, nil)
    }

    /// The collection a working link opens (route 19's `link_token`): not
    /// revoked, not expired, its collection still there; nil otherwise.
    func workingLink(_ token: String) -> UUID? {
        guard let found = try? open(token) else { return nil }
        if let row = found.1, row.revoked || row.expiresAt <= now() { return nil }
        return found.0
    }

    /// A link the server keeps: `token` opens `collection` in `role`.
    public func serverLink(_ token: String, to collection: UUID, role: SharedRole, expiresAt: Date? = nil,
                           revoked: Bool = false) {
        linkRows[token] = LinkRow(collection: collection, role: role,
                                  expiresAt: expiresAt ?? now().addingTimeInterval(14 * 24 * 3600), revoked: revoked)
    }

    /// The owner removed `userID`, or blocked them: their pages and
    /// elements go with them (api #177's `purge_user`).
    public func serverBar(_ userID: String, from collection: UUID) {
        collections[collection]?.members[userID] = nil
        collections[collection]?.barred.insert(userID)
        purge(userID, from: collection)
    }

    /// `userID` leaves, on their own phone (route 7 for oneself, then
    /// api #177's `purge_user`): they go, free to join again, and their
    /// pages and elements go with them (`purge`), each page a change in
    /// the feed, so the others' next pull has it.
    public func serverLeave(_ userID: String, from collection: UUID) {
        guard let found = collections[collection], found.members[userID] != nil else { return }
        collections[collection]?.members[userID] = nil
        _ = bump(collection, page: nil)
        purge(userID, from: collection)
    }

    /// The owner deleted the collection: its links answer 410 `collection_deleted`.
    public func serverDeleteCollection(_ id: UUID) {
        collections[id] = nil
        removals[id] = .deleted
    }
}

// MARK: - What api #175 checks on a page and a file

extension FakeSharingAPI {
    /// A page save as the server reads it: at most 200 elements and
    /// 256,000 bytes; `authors` names exactly the elements (`check_authors`):
    /// on an own page each is the page author's; on a page made together
    /// an element the stored version has (`before`) keeps its author there,
    /// and any other is the saver's. Every file registered for this page
    /// (or none yet) and uploaded; the snapshot a `snapshot` file.
    func checkDoc(_ save: PageSave, of pageID: UUID, author: String, saver: String,
                  before: [UUID: String]?) throws {
        let limits = SharedLimits.server
        guard save.doc.compactSize <= limits.documentBytes else { throw refuse(413, .docTooLarge) }
        let items = save.doc.memory.items
        guard items.count <= limits.elements else { throw refuse(422, .invalidDoc) }
        let named = Self.authors(save.doc)
        guard Set(named.keys) == Set(items.map(\.id)), save.doc.authors.count == items.count,
              items.allSatisfy({ item in
                  let expected = save.mode == .own ? author : before?[item.id] ?? saver
                  return named[item.id]?.lowercased() == expected.lowercased()
              })
        else { throw refuse(422, .authorMismatch) }
        var files = save.doc.fileNames.map { UUID(uuidString: String($0.prefix(36))) }
        if let snapshot = save.snapshotAssetID {
            guard registered[snapshot]?.kind == .snapshot else { throw refuse(422, .assetMissing) }
            files.append(snapshot)
        }
        for file in files {
            guard let file, assets[file] != nil, let row = registered[file],
                  row.pageID == nil || row.pageID == pageID else { throw refuse(422, .assetMissing) }
        }
    }

    /// A file registration: the kind's content types and decimal size.
    func checkFile(_ asset: AssetRegistration) throws {
        let types: Set<String>
        switch asset.kind {
        case .photo, .sticker, .backdrop: types = ["image/jpeg", "image/png"]
        case .audio: types = ["audio/mp4"]
        case .snapshot: types = ["image/jpeg"]
        }
        guard types.contains(asset.contentType) else { throw refuse(422, .unsupportedType) }
        guard asset.byteSize <= SharedLimits.server.bytes(for: asset.kind) else { throw refuse(413, .tooLarge) }
    }
}
