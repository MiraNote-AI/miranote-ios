import Foundation

/// An in-memory `/shared/*` server for unit and UI tests: nothing leaves
/// the process. It keeps collections, members, pages with versions, a
/// change feed with `seq`, and asset bytes; it logs every call so a test
/// can see that none was made. `failures` answers the next calls of a
/// route with an error instead.
@MainActor
public final class FakeSharingAPI: SharingAPI {
    struct Collection {
        var title: String
        var ownerID: String
        var coverPageID: UUID?
        var seq = 0
        var members: [String: SharedRole]
        var pages: [UUID: SharedPageChange] = [:]
        /// (seq, page id or nil for a collection or member change)
        var feed: [(seq: Int, page: UUID?)] = []
        /// Changes before this were pruned: an older cursor resyncs.
        var feedStart = 0
    }

    /// The signed-in caller.
    public var me: String
    /// Every call, as "METHOD route".
    public private(set) var calls: [String] = []
    /// Errors for the next calls of a route ("PUT page", "POST sync", ...).
    public var failures: [String: [SharingError]] = [:]
    /// At most this many pages per collection in one sync answer.
    public var pageLimit = 200
    public private(set) var assets: [UUID: Data] = [:]
    var collections: [UUID: Collection] = [:]
    var removals: [UUID: SharedRemoval.Why] = [:]
    private var names: [String: String] = [:]
    private var registered: [UUID: AssetRegistration] = [:]

    public init(me: String = "00000000-0000-4000-8000-000000000001") {
        self.me = me
    }

    private func record(_ route: String) throws {
        calls.append(route)
        if var queued = failures[route], !queued.isEmpty {
            let error = queued.removeFirst()
            failures[route] = queued
            throw error
        }
    }

    private func refuse(_ status: Int, _ reason: SharingReason) -> SharingError {
        .refused(status: status, reason: reason, detail: nil)
    }

    private func member(_ id: UUID) throws -> Collection {
        guard let collection = collections[id] else { throw refuse(404, .notFound) }
        guard collection.members[me] != nil else { throw refuse(403, .notMember) }
        return collection
    }

    private func bump(_ id: UUID, page: UUID?) -> Int {
        collections[id]!.seq += 1
        let seq = collections[id]!.seq
        collections[id]!.feed.append((seq, page))
        return seq
    }

    // MARK: Test helpers

    /// Another member's write: a page saved on another phone.
    public func serverSave(page: SharedPageChange, in id: UUID) {
        let seq = bump(id, page: page.id)
        var page = page
        page.seq = seq
        collections[id]?.pages[page.id] = page
    }

    /// Someone else made a collection and the caller is in it.
    public func serverCreate(_ id: UUID, title: String, owner: String, members: [String: SharedRole]) {
        collections[id] = Collection(title: title, ownerID: owner, members: members)
        _ = bump(id, page: nil)
    }

    /// The caller leaves the collection by someone else's hand.
    public func serverRemoveMe(from id: UUID, why: SharedRemoval.Why) {
        if why == .deleted { collections[id] = nil } else { collections[id]?.members[me] = nil }
        removals[id] = why
    }

    /// Forgets the feed up to now: cursors before it get a resync.
    public func serverPruneFeed(of id: UUID) {
        guard let seq = collections[id]?.seq else { return }
        collections[id]?.feedStart = seq
        collections[id]?.feed = []
    }

    public func serverPage(_ pageID: UUID, in id: UUID) -> SharedPageChange? {
        collections[id]?.pages[pageID]
    }

    public func serverHasCollection(_ id: UUID) -> Bool { collections[id] != nil }

    // MARK: Routes

    public func profile() async throws -> SharedProfile {
        try record("GET profile")
        return SharedProfile(displayName: names[me])
    }

    public func setProfile(displayName: String) async throws -> SharedProfile {
        try record("PUT profile")
        names[me] = displayName
        return SharedProfile(displayName: displayName)
    }

    public func putCollection(_ id: UUID, title: String) async throws -> CollectionPut {
        try record("PUT collection")
        if collections[id] == nil {
            collections[id] = Collection(title: title, ownerID: me, members: [me: .owner])
            _ = bump(id, page: nil)
            return .created
        }
        guard try member(id).members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        collections[id]?.title = title
        _ = bump(id, page: nil)
        return .renamed
    }

    public func deleteCollection(_ id: UUID) async throws {
        try record("DELETE collection")
        guard try member(id).members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        collections[id] = nil
    }

    public func sync(cursors: [UUID: Int]) async throws -> SyncAnswer {
        try record("POST sync")
        var answer = SyncAnswer(collections: [], serverTime: Date())
        for (id, collection) in collections.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let role = collection.members[me] else { continue }
            let cursor = cursors[id] ?? 0
            let resync = cursor < collection.feedStart || (cursor == 0 && collection.feedStart > 0)
            var memberChange = cursor == 0 || resync
            // Each changed page's last change after the cursor.
            var last: [UUID: Int] = [:]
            if resync || cursor == 0 {
                for page in collection.pages.values { last[page.id] = page.seq }
            } else {
                let later = collection.feed.filter { $0.seq > cursor }
                memberChange = later.contains { $0.page == nil }
                for change in later { if let page = change.page { last[page] = change.seq } }
            }
            let pages = last.map { pageID, seq in
                collection.pages[pageID] ?? SharedPageChange(id: pageID, seq: seq, deleted: true)
            }.sorted { $0.seq < $1.seq }
            let sent = Array(pages.prefix(pageLimit))
            let hasMore = pages.count > pageLimit
            let members = collection.members
                .map { SharedMember(userID: $0.key, displayName: names[$0.key], role: $0.value) }
                .sorted { $0.userID < $1.userID }
            answer.collections.append(SyncCollection(
                id: id, title: collection.title, ownerID: collection.ownerID, coverPageID: collection.coverPageID,
                role: role, seq: hasMore ? sent.last?.seq ?? cursor : collection.seq,
                members: memberChange ? members : nil, pages: sent, hasMore: hasMore, resync: resync))
        }
        for id in cursors.keys where collections[id]?.members[me] == nil {
            answer.removed.append(SyncRemoval(id: id, why: removals[id] ?? .removed))
        }
        answer.removed.sort { $0.id.uuidString < $1.id.uuidString }
        return answer
    }

    public func setRole(_ role: SharedRole, of userID: String, in collection: UUID) async throws -> SharedMember {
        try record("PATCH member")
        guard try member(collection).members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        collections[collection]?.members[userID] = role
        _ = bump(collection, page: nil)
        return SharedMember(userID: userID, displayName: names[userID], role: role)
    }

    public func removeMember(_ userID: String, from collection: UUID) async throws {
        try record("DELETE member")
        let found = try member(collection)
        if userID == me, found.members[me] == .owner { throw refuse(409, .ownerMustTransfer) }
        guard userID == me || found.members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        collections[collection]?.members[userID] = nil
        if userID == me { removals[collection] = .left }
        _ = bump(collection, page: nil)
    }

    public func transferOwner(of collection: UUID, to userID: String) async throws {
        try record("POST owner")
        guard try member(collection).members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        collections[collection]?.members[me] = .editor
        collections[collection]?.members[userID] = .owner
        collections[collection]?.ownerID = userID
        _ = bump(collection, page: nil)
    }

    public func link(for collection: UUID, role: SharedRole, reset: Bool) async throws -> SharedLink {
        try record("POST link")
        _ = try member(collection)
        return SharedLink(linkID: UUID(), role: role, url: URL(string: "https://share.miranote.test/s/token")!,
                          expiresAt: Date().addingTimeInterval(14 * 24 * 3600))
    }

    public func revokeLink(_ linkID: UUID, in collection: UUID) async throws {
        try record("DELETE link")
    }

    public func linkInfo(token: String) async throws -> SharedLinkInfo {
        try record("GET link")
        throw refuse(404, .notFound)
    }

    public func join(token: String, displayName: String?) async throws -> JoinAnswer {
        try record("POST join")
        // The token is the collection id in the fake.
        guard let id = UUID(uuidString: token), collections[id] != nil else { throw refuse(404, .notFound) }
        collections[id]?.members[me] = .editor
        _ = bump(id, page: nil)
        return JoinAnswer(collectionID: id, role: .editor)
    }

    public func putPage(_ pageID: UUID, in collection: UUID, save: PageSave) async throws -> PageSaved {
        try record("PUT page")
        let found = try member(collection)
        guard found.members[me] != .viewer else { throw refuse(403, .forbiddenRole) }
        let current = found.pages[pageID]?.version ?? 0
        guard save.baseVersion == current else { throw refuse(409, .versionConflict(currentVersion: current)) }
        let missing = save.doc.fileNames.contains { name in
            UUID(uuidString: String(name.prefix(36))).map { assets[$0] == nil } ?? true
        }
        guard !missing else { throw refuse(422, .assetMissing) }
        let seq = bump(collection, page: pageID)
        let author = found.pages[pageID]?.authorID ?? me
        collections[collection]?.pages[pageID] = SharedPageChange(
            id: pageID, seq: seq, mode: save.mode, authorID: author, version: current + 1, doc: save.doc,
            snapshotAssetID: save.snapshotAssetID)
        return PageSaved(version: current + 1, seq: seq)
    }

    public func page(_ pageID: UUID, in collection: UUID) async throws -> SharedPageChange {
        try record("GET page")
        guard let page = try member(collection).pages[pageID] else { throw refuse(404, .notFound) }
        return page
    }

    public func deletePage(_ pageID: UUID, in collection: UUID) async throws {
        try record("DELETE page")
        guard try member(collection).pages[pageID] != nil else { throw refuse(404, .notFound) }
        collections[collection]?.pages[pageID] = nil
        _ = bump(collection, page: pageID)
    }

    public func setPresence(editing: Bool, page pageID: UUID, in collection: UUID) async throws {
        try record("PUT presence")
    }

    public func registerAsset(_ asset: AssetRegistration, in collection: UUID) async throws -> AssetRegistered {
        try record("POST asset")
        _ = try member(collection)
        registered[asset.assetID] = asset
        if assets[asset.assetID] != nil { return .ready }
        let url = URL(string: "https://storage.miranote.test/c/\(collection.uuidString)/\(asset.assetID.uuidString)")!
        return .upload(UploadTarget(url: url, headers: ["Content-Type": asset.contentType],
                                    expiresAt: Date().addingTimeInterval(900)))
    }

    public func assetURLs(_ assetIDs: [UUID], in collection: UUID) async throws -> AssetURLs {
        try record("POST asset urls")
        _ = try member(collection)
        var urls: [UUID: URL] = [:]
        for id in assetIDs where assets[id] != nil {
            urls[id] = URL(string: "https://storage.miranote.test/get/\(id.uuidString)")!
        }
        return AssetURLs(urls: urls, expiresAt: Date().addingTimeInterval(3600))
    }

    public func report(_ report: SharedReport) async throws -> UUID {
        try record("POST report")
        return UUID()
    }

    public func block(_ userID: String) async throws { try record("PUT block") }
    public func unblock(_ userID: String) async throws { try record("DELETE block") }

    public func blocks() async throws -> [BlockedUser] {
        try record("GET blocks")
        return []
    }

    public func upload(_ data: Data, to target: UploadTarget) async throws {
        try record("PUT storage")
        guard let id = UUID(uuidString: target.url.lastPathComponent) else {
            throw SharingError.unavailable(status: 403)
        }
        assets[id] = data
    }

    public func download(_ url: URL) async throws -> Data {
        try record("GET storage")
        guard let id = UUID(uuidString: url.lastPathComponent), let data = assets[id] else {
            throw SharingError.unavailable(status: 404)
        }
        return data
    }

    /// Bytes another member uploaded.
    public func serverStore(asset id: UUID, data: Data) {
        assets[id] = data
    }
}
