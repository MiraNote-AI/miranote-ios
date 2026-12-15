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
        /// When a member joined, if the test said (route 6's `joined_at`).
        var joined: [String: Date] = [:]
        var pages: [UUID: SharedPageChange] = [:]
        /// (seq, page id or nil for a collection or member change)
        var feed: [(seq: Int, page: UUID?)] = []
        /// Changes before this were pruned: an older cursor resyncs.
        var feedStart = 0
        /// The live invite link of each role (design.md 3: one per role).
        var links: [SharedRole: SharedLink] = [:]
        /// Removed by the owner, or blocked by them: a link lets them in no more.
        var barred: Set<String> = []
    }

    /// An invite link the server keeps, by its token (routes 11 and 12).
    struct LinkRow {
        var collection: UUID
        var role: SharedRole
        var expiresAt: Date
        var revoked = false
    }

    /// The signed-in caller.
    public var me: String
    /// Every call, as "METHOD route".
    public private(set) var calls: [String] = []
    /// Errors for the next calls of a route ("PUT page", "POST sync", ...).
    public var failures: [String: [SharingError]] = [:]
    /// At most this many pages per collection in one sync answer.
    public var pageLimit = 200
    /// The cursors the last sync sent.
    public private(set) var lastCursors: [UUID: Int] = [:]
    /// Awaited before a route answers, to hold a call mid-flight.
    public var gate: (@MainActor (String) async -> Void)?
    public private(set) var assets: [UUID: Data] = [:]
    /// The server's clock, for link expiry.
    public var now: () -> Date = Date.init
    /// Links made so far: each new one gets a new token.
    private var linksMade = 0
    var collections: [UUID: Collection] = [:]
    var removals: [UUID: SharedRemoval.Why] = [:]
    var linkRows: [String: LinkRow] = [:]
    /// The caller's sharing is suspended (api #178): joins and every write
    /// that adds or changes content, names or membership are refused.
    public var suspended = false
    /// Every report stored (route 19), and when.
    public internal(set) var serverReports: [SharedReport] = []
    var reportTimes: [Date] = []
    /// Whom the caller blocked (route 20), newest first.
    var blocked: [String] = []
    var names: [String: String] = [:]
    /// Each file as registered: its page, kind, type and size (api #175).
    public private(set) var registered: [UUID: AssetRegistration] = [:]

    public init(me: String = "00000000-0000-4000-8000-000000000001") {
        self.me = me
    }

    func record(_ route: String) async throws {
        calls.append(route)
        await gate?(route)
        if var queued = failures[route], !queued.isEmpty {
            let error = queued.removeFirst()
            failures[route] = queued
            throw error
        }
    }

    func refuse(_ status: Int, _ reason: SharingReason) -> SharingError {
        .refused(status: status, reason: reason, detail: nil)
    }

    private func member(_ id: UUID) throws -> Collection {
        guard let collection = collections[id] else { throw refuse(404, .notFound) }
        guard collection.members[me] != nil else { throw refuse(403, .notMember) }
        return collection
    }

    func bump(_ id: UUID, page: UUID?) -> Int {
        collections[id]!.seq += 1
        let seq = collections[id]!.seq
        collections[id]!.feed.append((seq, page))
        return seq
    }

    // MARK: Routes

    public func profile() async throws -> SharedProfile {
        try await record("GET profile")
        return SharedProfile(displayName: names[me])
    }

    public func setProfile(displayName: String) async throws -> SharedProfile {
        try await record("PUT profile")
        try writer()
        names[me] = displayName
        return SharedProfile(displayName: displayName)
    }

    /// As api #174: a create writes two changes (the collection, then its
    /// owner's membership); a rename to the same title, a retried create
    /// among them, writes none.
    public func putCollection(_ id: UUID, title: String) async throws -> CollectionPut {
        try await record("PUT collection")
        try writer()
        if collections[id] == nil {
            collections[id] = Collection(title: title, ownerID: me, members: [me: .owner])
            _ = bump(id, page: nil)
            _ = bump(id, page: nil)
            return .created
        }
        guard try member(id).members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        if collections[id]?.title != title {
            collections[id]?.title = title
            _ = bump(id, page: nil)
        }
        return .renamed
    }

    public func deleteCollection(_ id: UUID) async throws {
        try await record("DELETE collection")
        guard try member(id).members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        collections[id] = nil
        removals[id] = .deleted
    }

    public func sync(cursors: [UUID: Int]) async throws -> SyncAnswer {
        try await record("POST sync")
        lastCursors = cursors
        var answer = SyncAnswer(collections: [], serverTime: Date(), blockedUserIDs: blocked)
        for (id, collection) in collections.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let role = collection.members[me] else { continue }
            let cursor = cursors[id] ?? 0
            let resync = cursor < collection.feedStart
            let memberChange = cursor == 0 || resync
                || collection.feed.contains { $0.seq > cursor && $0.page == nil }
            // Each page written after the cursor, and (unless the feed
            // that says so is gone: resync) each page deleted after it.
            var last: [UUID: Int] = [:]
            for page in collection.pages.values where page.seq > cursor { last[page.id] = page.seq }
            if !resync {
                for change in collection.feed where change.seq > cursor {
                    if let page = change.page, collection.pages[page] == nil { last[page] = change.seq }
                }
            }
            let pages = last.map { pageID, seq in
                collection.pages[pageID] ?? SharedPageChange(id: pageID, seq: seq, deleted: true)
            }.sorted { $0.seq < $1.seq }
            let sent = Array(pages.prefix(pageLimit))
            let hasMore = pages.count > pageLimit
            let members = collection.members
                .map { SharedMember(userID: $0.key, displayName: names[$0.key], role: $0.value,
                                    joinedAt: collection.joined[$0.key]) }
                .sorted { $0.userID < $1.userID }
            answer.collections.append(SyncCollection(
                id: id, title: collection.title, ownerID: collection.ownerID, coverPageID: collection.coverPageID,
                role: role, seq: hasMore ? sent.last?.seq ?? cursor : collection.seq,
                members: memberChange ? members : nil, pages: sent, hasMore: hasMore, resync: resync,
                pageIDs: resync ? collection.pages.keys.sorted { $0.uuidString < $1.uuidString } : nil))
        }
        // A collection that is gone left no feed: it reads as deleted (ios #316, api #176).
        for id in cursors.keys where collections[id]?.members[me] == nil {
            let why = removals[id] ?? (collections[id] == nil ? .deleted : .removed)
            answer.removed.append(SyncRemoval(id: id, why: why))
        }
        answer.removed.sort { $0.id.uuidString < $1.id.uuidString }
        return answer
    }

    public func setRole(_ role: SharedRole, of userID: String, in collection: UUID) async throws -> SharedMember {
        try await record("PATCH member")
        try writer()
        let found = try member(collection)
        guard found.members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        guard role != .owner else { throw refuse(422, .other("invalid_role")) }
        guard userID != me else { throw refuse(409, .ownerMustTransfer) }
        guard found.members[userID] != nil else { throw refuse(404, .notFound) }
        collections[collection]?.members[userID] = role
        _ = bump(collection, page: nil)
        return SharedMember(userID: userID, displayName: names[userID], role: role)
    }

    public func removeMember(_ userID: String, from collection: UUID) async throws {
        try await record("DELETE member")
        let found = try member(collection)
        if userID == me, found.members[me] == .owner { throw refuse(409, .ownerMustTransfer) }
        guard userID == me || found.members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        guard found.members[userID] != nil else { throw refuse(404, .notFound) }
        collections[collection]?.members[userID] = nil
        if userID == me { removals[collection] = .left } else { collections[collection]?.barred.insert(userID) }
        _ = bump(collection, page: nil)
        // Their own pages leave with them (api #177).
        for page in found.pages.values where page.authorID == userID && page.mode != .together {
            collections[collection]?.pages[page.id] = nil
            _ = bump(collection, page: page.id)
        }
    }

    public func transferOwner(of collection: UUID, to userID: String) async throws {
        try await record("POST owner")
        let found = try member(collection)
        guard found.members[me] == .owner else { throw refuse(403, .forbiddenRole) }
        guard found.members[userID] == .editor else { throw refuse(409, .notAnEditor) }
        collections[collection]?.members[me] = .editor
        collections[collection]?.members[userID] = .owner
        collections[collection]?.ownerID = userID
        _ = bump(collection, page: nil)
    }

    public func revokeLink(_ linkID: UUID, in collection: UUID) async throws {
        try await record("DELETE link")
    }

    public func putPage(_ pageID: UUID, in collection: UUID, save: PageSave) async throws -> PageSaved {
        try await record("PUT page")
        try writer()
        let found = try member(collection)
        guard found.members[me] != .viewer else { throw refuse(403, .forbiddenRole) }
        let current = found.pages[pageID]?.version ?? 0
        guard save.baseVersion == current else { throw refuse(409, .versionConflict(currentVersion: current)) }
        let author = found.pages[pageID]?.authorID ?? me
        try checkDoc(save, of: pageID, author: author)
        let seq = bump(collection, page: pageID)
        collections[collection]?.pages[pageID] = SharedPageChange(
            id: pageID, seq: seq, mode: save.mode, authorID: author, version: current + 1, doc: save.doc,
            snapshotAssetID: save.snapshotAssetID)
        return PageSaved(version: current + 1, seq: seq)
    }

    public func page(_ pageID: UUID, in collection: UUID) async throws -> SharedPageChange {
        try await record("GET page")
        guard let page = try member(collection).pages[pageID] else { throw refuse(404, .notFound) }
        return page
    }

    /// As api #175 route 15: its author while an owner or editor, or the
    /// owner, any page.
    public func deletePage(_ pageID: UUID, in collection: UUID) async throws {
        try await record("DELETE page")
        let found = try member(collection)
        guard let page = found.pages[pageID] else { throw refuse(404, .notFound) }
        let role = found.members[me]
        guard role == .owner || (role == .editor && page.authorID == me) else { throw refuse(403, .forbiddenRole) }
        collections[collection]?.pages[pageID] = nil
        _ = bump(collection, page: pageID)
    }

    public func setPresence(editing: Bool, page pageID: UUID, in collection: UUID) async throws {
        try await record("PUT presence")
        try writer()
    }

    public func registerAsset(_ asset: AssetRegistration, in collection: UUID) async throws -> AssetRegistered {
        try await record("POST asset")
        try writer()
        _ = try member(collection)
        try checkFile(asset)
        registered[asset.assetID] = asset
        if assets[asset.assetID] != nil { return .ready }
        let url = URL(string: "https://storage.miranote.test/c/\(collection.uuidString)/\(asset.assetID.uuidString)")!
        return .upload(UploadTarget(url: url, headers: ["Content-Type": asset.contentType],
                                    expiresAt: Date().addingTimeInterval(900)))
    }

    public func assetURLs(_ assetIDs: [UUID], in collection: UUID) async throws -> AssetURLs {
        try await record("POST asset urls")
        _ = try member(collection)
        var urls: [UUID: URL] = [:]
        for id in assetIDs where assets[id] != nil {
            urls[id] = URL(string: "https://storage.miranote.test/get/\(id.uuidString)")!
        }
        return AssetURLs(urls: urls, expiresAt: Date().addingTimeInterval(3600))
    }

    public func upload(_ data: Data, to target: UploadTarget) async throws {
        try await record("PUT storage")
        guard let id = UUID(uuidString: target.url.lastPathComponent) else {
            throw SharingError.unavailable(status: 403)
        }
        assets[id] = data
    }

    public func download(_ url: URL) async throws -> Data {
        try await record("GET storage")
        guard let id = UUID(uuidString: url.lastPathComponent), let data = assets[id] else {
            throw SharingError.unavailable(status: 404)
        }
        return data
    }
}

// MARK: - Invite links

extension FakeSharingAPI {
    /// As api #174: owner and editors get the live link of a role, made
    /// when first asked for, for 14 days; only the owner resets it (Q5,
    /// Q14). Its token joins (`join(token:)`): `<id>:<role>:<n>`.
    public func link(for collection: UUID, role: SharedRole, reset: Bool) async throws -> SharedLink {
        try await record("POST link")
        try writer()
        let found = try member(collection)
        guard role != .owner else { throw refuse(422, .other("invalid_role")) }
        guard found.members[me] != .viewer, !reset || found.members[me] == .owner else {
            throw refuse(403, .forbiddenRole)
        }
        if !reset, let live = found.links[role], live.expiresAt > now() { return live }
        linksMade += 1
        let token = "\(collection.uuidString.lowercased()):\(role.rawValue):\(linksMade)"
        let link = SharedLink(linkID: UUID(), role: role, url: URL(string: "https://share.miranote.test/s/\(token)")!,
                              expiresAt: now().addingTimeInterval(14 * 24 * 3600))
        collections[collection]?.links[role] = link
        return link
    }
}

// MARK: - Test helpers: the other members, and what the server holds

extension FakeSharingAPI {
    /// Another member's write: a page saved on another phone.
    public func serverSave(page: SharedPageChange, in id: UUID) {
        let seq = bump(id, page: page.id)
        var page = page
        page.seq = seq
        collections[id]?.pages[page.id] = page
    }

    /// Someone else made a collection and the caller is in it.
    public func serverCreate(_ id: UUID, title: String, owner: String, members: [String: SharedRole],
                             joined: [String: Date] = [:]) {
        collections[id] = Collection(title: title, ownerID: owner, members: members, joined: joined)
        _ = bump(id, page: nil)
    }

    /// A member's display name (their profile, route 2).
    public func serverSetName(_ name: String?, for userID: String) {
        names[userID] = name
    }

    /// The owner, on another phone, changes a member's role, or adds them
    /// (`nil` takes them out).
    public func serverSetRole(_ role: SharedRole?, of userID: String, in id: UUID) {
        collections[id]?.members[userID] = role
        _ = bump(id, page: nil)
    }

    /// The caller leaves the collection by someone else's hand.
    public func serverRemoveMe(from id: UUID, why: SharedRemoval.Why) {
        if why == .deleted { collections[id] = nil } else { collections[id]?.members[me] = nil }
        removals[id] = why
    }

    /// Another member (or the owner) deleted a page.
    public func serverDelete(page pageID: UUID, in id: UUID) {
        collections[id]?.pages[pageID] = nil
        _ = bump(id, page: pageID)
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

    /// The collection's title on the server.
    public func serverTitle(of id: UUID) -> String? { collections[id]?.title }

    /// The name the caller set (route 2).
    public var serverDisplayName: String? { names[me] }

    /// Bytes another member uploaded.
    public func serverStore(asset id: UUID, data: Data) {
        assets[id] = data
    }
}
