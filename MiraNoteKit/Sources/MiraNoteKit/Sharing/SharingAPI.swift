import Foundation

/// The `/shared/*` routes (design.md 6.2, routes 1-20), served by the
/// accounts deployable. Every call needs a signed-in writer. Ids are made
/// on the phone, so a retried PUT repeats itself harmlessly.
public protocol SharingAPI: Sendable {
    // 1-2
    func profile() async throws -> SharedProfile
    func setProfile(displayName: String) async throws -> SharedProfile
    // 3-4
    func putCollection(_ id: UUID, title: String) async throws -> CollectionPut
    func deleteCollection(_ id: UUID) async throws
    // 5
    func sync(cursors: [UUID: Int]) async throws -> SyncAnswer
    // 6-8
    func setRole(_ role: SharedRole, of userID: String, in collection: UUID) async throws -> SharedMember
    /// Yourself: leave. Someone else: remove them (owner).
    func removeMember(_ userID: String, from collection: UUID) async throws
    func transferOwner(of collection: UUID, to userID: String) async throws
    // 9-12
    func link(for collection: UUID, role: SharedRole, reset: Bool) async throws -> SharedLink
    func revokeLink(_ linkID: UUID, in collection: UUID) async throws
    func linkInfo(token: String) async throws -> SharedLinkInfo
    func join(token: String, displayName: String?) async throws -> JoinAnswer
    // 13-16
    func putPage(_ pageID: UUID, in collection: UUID, save: PageSave) async throws -> PageSaved
    func page(_ pageID: UUID, in collection: UUID) async throws -> SharedPageChange
    func deletePage(_ pageID: UUID, in collection: UUID) async throws
    /// "I am editing this page" for 45 s, or no more (design.md 2.3):
    /// sent by `SharedPresenceSender` only, never through the outbox.
    func setPresence(editing: Bool, page pageID: UUID, in collection: UUID) async throws
    // 17-18
    func registerAsset(_ asset: AssetRegistration, in collection: UUID) async throws -> AssetRegistered
    func assetURLs(_ assetIDs: [UUID], in collection: UUID) async throws -> AssetURLs
    // 19-20
    func report(_ report: SharedReport) async throws -> UUID
    func block(_ userID: String) async throws
    func unblock(_ userID: String) async throws
    func blocks() async throws -> [BlockedUser]
    /// The presigned PUT straight to storage, without our token.
    func upload(_ data: Data, to target: UploadTarget) async throws
    /// A presigned GET from `assetURLs`, without our token.
    func download(_ url: URL) async throws -> Data
}

// MARK: - Bodies and answers (snake_case on the wire)

public struct SharedProfile: Codable, Equatable, Sendable {
    public var displayName: String?
    enum CodingKeys: String, CodingKey { case displayName = "display_name" }
    public init(displayName: String?) { self.displayName = displayName }
}

/// Route 3: 201 made (the caller owns it) or 200 renamed.
public enum CollectionPut: Equatable, Sendable { case created, renamed }

public struct SharedLink: Codable, Equatable, Sendable {
    public var linkID: UUID
    public var role: SharedRole
    public var url: URL
    public var expiresAt: Date
    enum CodingKeys: String, CodingKey {
        case linkID = "link_id", role, url, expiresAt = "expires_at"
    }
    public init(linkID: UUID, role: SharedRole, url: URL, expiresAt: Date) {
        self.linkID = linkID
        self.role = role
        self.url = url
        self.expiresAt = expiresAt
    }
}

/// Route 11: what an invite shows before joining.
public struct SharedLinkInfo: Codable, Equatable, Sendable {
    public struct Collection: Codable, Equatable, Sendable {
        public var title: String
        public var ownerName: String?
        public var memberCount: Int
        public var pageCount: Int
        public var coverURL: URL?
        enum CodingKeys: String, CodingKey {
            case title, ownerName = "owner_name", memberCount = "member_count"
            case pageCount = "page_count", coverURL = "cover_url"
        }
    }

    public var collection: Collection
    public var role: SharedRole
    public var expiresAt: Date
    /// The caller is already in it.
    public var member: Bool
    enum CodingKeys: String, CodingKey { case collection, role, expiresAt = "expires_at", member }
}

public struct JoinAnswer: Codable, Equatable, Sendable {
    public var collectionID: UUID
    public var role: SharedRole
    enum CodingKeys: String, CodingKey { case collectionID = "collection_id", role }
    public init(collectionID: UUID, role: SharedRole) {
        self.collectionID = collectionID
        self.role = role
    }
}

/// Route 13's body.
public struct PageSave: Codable, Equatable, Sendable {
    public var baseVersion: Int
    public var mode: SharedPageMode
    public var doc: SharedPageDoc
    public var snapshotAssetID: UUID?
    enum CodingKeys: String, CodingKey {
        case baseVersion = "base_version", mode, doc, snapshotAssetID = "snapshot_asset_id"
    }
    public init(baseVersion: Int, mode: SharedPageMode, doc: SharedPageDoc, snapshotAssetID: UUID?) {
        self.baseVersion = baseVersion
        self.mode = mode
        self.doc = doc
        self.snapshotAssetID = snapshotAssetID
    }
}

public struct PageSaved: Codable, Equatable, Sendable {
    public var version: Int
    public var seq: Int
    public init(version: Int, seq: Int) {
        self.version = version
        self.seq = seq
    }
}

/// A page as route 14 answers it, and one entry of a sync's `pages`: a
/// deleted page is only `{"id", "seq", "deleted": true}`.
public struct SharedPageChange: Codable, Equatable, Sendable {
    public var id: UUID
    /// The change number that wrote it.
    public var seq: Int
    public var deleted: Bool
    public var mode: SharedPageMode?
    public var authorID: String?
    public var version: Int?
    public var doc: SharedPageDoc?
    public var snapshotAssetID: UUID?
    enum CodingKeys: String, CodingKey {
        case id, seq, deleted, mode, authorID = "author_id", version, doc, snapshotAssetID = "snapshot_asset_id"
    }

    public init(id: UUID, seq: Int, deleted: Bool = false, mode: SharedPageMode? = nil, authorID: String? = nil,
                version: Int? = nil, doc: SharedPageDoc? = nil, snapshotAssetID: UUID? = nil) {
        self.id = id
        self.seq = seq
        self.deleted = deleted
        self.mode = mode
        self.authorID = authorID
        self.version = version
        self.doc = doc
        self.snapshotAssetID = snapshotAssetID
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try box.decode(UUID.self, forKey: .id),
                  seq: try box.decodeIfPresent(Int.self, forKey: .seq) ?? 0,
                  deleted: try box.decodeIfPresent(Bool.self, forKey: .deleted) ?? false,
                  mode: try box.decodeIfPresent(SharedPageMode.self, forKey: .mode),
                  authorID: try box.decodeIfPresent(String.self, forKey: .authorID),
                  version: try box.decodeIfPresent(Int.self, forKey: .version),
                  doc: try box.decodeIfPresent(SharedPageDoc.self, forKey: .doc),
                  snapshotAssetID: try box.decodeIfPresent(UUID.self, forKey: .snapshotAssetID))
    }
}

/// Route 17's body.
public struct AssetRegistration: Codable, Equatable, Sendable {
    public var assetID: UUID
    public var pageID: UUID?
    public var kind: SharedAssetUpload.Kind
    public var contentType: String
    public var byteSize: Int
    /// Lowercase hex.
    public var sha256: String
    enum CodingKeys: String, CodingKey {
        case assetID = "asset_id", pageID = "page_id", kind, contentType = "content_type"
        case byteSize = "byte_size", sha256
    }
    public init(assetID: UUID, pageID: UUID?, kind: SharedAssetUpload.Kind, contentType: String,
                byteSize: Int, sha256: String) {
        self.assetID = assetID
        self.pageID = pageID
        self.kind = kind
        self.contentType = contentType
        self.byteSize = byteSize
        self.sha256 = sha256
    }
}

public struct UploadTarget: Codable, Equatable, Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var expiresAt: Date
    enum CodingKeys: String, CodingKey { case url, method, headers, expiresAt = "expires_at" }
    public init(url: URL, method: String = "PUT", headers: [String: String] = [:], expiresAt: Date) {
        self.url = url
        self.method = method
        self.headers = headers
        self.expiresAt = expiresAt
    }
}

/// Route 17: where to PUT the bytes (201), or already there (200).
public enum AssetRegistered: Equatable, Sendable {
    case upload(UploadTarget)
    case ready
}

public struct AssetURLs: Equatable, Sendable {
    public var urls: [UUID: URL]
    public var expiresAt: Date
    public init(urls: [UUID: URL], expiresAt: Date) {
        self.urls = urls
        self.expiresAt = expiresAt
    }
}

/// Route 19's reasons (design.md 11). The server also takes `self_harm`;
/// v0 offers "Violence or self-harm" as `violence` alone (ios #322).
public enum SharedReportReason: String, Codable, CaseIterable, Sendable {
    case spam, sexual, harassment, violence, other
}

/// Route 19's body. A member names the collection; someone holding a link
/// who has not joined sends the link's token instead, and no collection
/// id: the server finds the collection from the link (api #188). Absent
/// fields are left out of the JSON.
public struct SharedReport: Codable, Equatable, Sendable {
    /// The longest note, in Unicode scalars as the server counts them.
    public static let noteLimit = 500

    public var collectionID: UUID?
    public var pageID: UUID?
    public var userID: String?
    public var reason: SharedReportReason
    public var note: String?
    public var linkToken: String?
    enum CodingKeys: String, CodingKey {
        case collectionID = "collection_id", pageID = "page_id", userID = "user_id", reason, note
        case linkToken = "link_token"
    }

    /// A member's report of the collection, a page or a person. The note
    /// is cleaned as `note(_:)` does.
    public init(collectionID: UUID, pageID: UUID? = nil, userID: String? = nil, reason: SharedReportReason,
                note: String? = nil) {
        self.collectionID = collectionID
        self.pageID = pageID
        self.userID = userID
        self.reason = reason
        self.note = note.flatMap(Self.note)
    }

    /// A report from a share link, before joining.
    public init(linkToken: String, reason: SharedReportReason, note: String? = nil) {
        self.linkToken = linkToken
        self.reason = reason
        self.note = note.flatMap(Self.note)
    }

    /// The note as it is sent: line breaks as `\n`, no other control
    /// character but tabs (the server refuses them), trimmed; nil when
    /// nothing is left.
    public static func note(_ raw: String) -> String? {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: lines.unicodeScalars.filter {
            $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
        })
        let trimmed = String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// How long the note is as the server counts it (Unicode scalars,
    /// after cleaning): at most `noteLimit` goes.
    public static func noteLength(_ raw: String) -> Int {
        note(raw)?.unicodeScalars.count ?? 0
    }
}

public struct BlockedUser: Codable, Equatable, Sendable {
    public var userID: String
    public var displayName: String?
    enum CodingKeys: String, CodingKey { case userID = "user_id", displayName = "display_name" }
    public init(userID: String, displayName: String?) {
        self.userID = userID
        self.displayName = displayName
    }
}

// MARK: - Sync (route 5, design.md 5.1)

public struct SyncAnswer: Codable, Equatable, Sendable {
    public var collections: [SyncCollection]
    public var removed: [SyncRemoval]
    public var serverTime: Date?
    /// Everyone the caller blocked (api #176): their pages and elements
    /// still come, and the phone hides them. nil: the answer did not say.
    public var blockedUserIDs: [String]?
    enum CodingKeys: String, CodingKey {
        case collections, removed, serverTime = "server_time", blockedUserIDs = "blocked_user_ids"
    }
    public init(collections: [SyncCollection], removed: [SyncRemoval] = [], serverTime: Date? = nil,
                blockedUserIDs: [String]? = nil) {
        self.collections = collections
        self.removed = removed
        self.serverTime = serverTime
        self.blockedUserIDs = blockedUserIDs
    }
}

/// One collection's changes after the cursor sent for it. With `resync`
/// (a cursor older than the 30-day feed), the deletions since it are
/// lost: `pageIDs` lists every page there is, and `pages` still holds
/// only the pages written after the cursor, 200 at a time.
public struct SyncCollection: Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var ownerID: String
    public var coverPageID: UUID?
    /// The caller's role.
    public var role: SharedRole
    /// The cursor to send next time.
    public var seq: Int
    /// nil: unchanged since the cursor.
    public var members: [SharedMember]?
    public var pages: [SharedPageChange]
    /// More pages wait: ask again with `seq`.
    public var hasMore: Bool
    /// The deletions since the cursor are lost: drop pages not in `pageIDs`.
    public var resync: Bool
    /// With `resync`: the id of every page in the collection. Without it,
    /// a resync's `pages` must be every page, in one answer.
    public var pageIDs: [UUID]?
    /// Who is editing which page now (route 16, design.md 2.3): every row
    /// still running, whatever the cursor. Empty when the answer has none.
    public var editing: [SharedEditing]
    enum CodingKeys: String, CodingKey {
        case id, title, ownerID = "owner_id", coverPageID = "cover_page_id", role, seq, members, pages
        case hasMore = "has_more", resync, pageIDs = "page_ids", editing
    }

    public init(id: UUID, title: String, ownerID: String, coverPageID: UUID? = nil, role: SharedRole, seq: Int,
                members: [SharedMember]? = nil, pages: [SharedPageChange] = [], hasMore: Bool = false,
                resync: Bool = false, pageIDs: [UUID]? = nil, editing: [SharedEditing] = []) {
        self.id = id
        self.title = title
        self.ownerID = ownerID
        self.coverPageID = coverPageID
        self.role = role
        self.seq = seq
        self.members = members
        self.pages = pages
        self.hasMore = hasMore
        self.resync = resync
        self.pageIDs = pageIDs
        self.editing = editing
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try box.decode(UUID.self, forKey: .id), title: try box.decode(String.self, forKey: .title),
                  ownerID: try box.decode(String.self, forKey: .ownerID),
                  coverPageID: try box.decodeIfPresent(UUID.self, forKey: .coverPageID),
                  role: try box.decode(SharedRole.self, forKey: .role), seq: try box.decode(Int.self, forKey: .seq),
                  members: try box.decodeIfPresent([SharedMember].self, forKey: .members),
                  pages: try box.decodeIfPresent([SharedPageChange].self, forKey: .pages) ?? [],
                  hasMore: try box.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false,
                  resync: try box.decodeIfPresent(Bool.self, forKey: .resync) ?? false,
                  pageIDs: try box.decodeIfPresent([UUID].self, forKey: .pageIDs),
                  editing: try box.decodeIfPresent([SharedEditing].self, forKey: .editing) ?? [])
    }
}

public struct SyncRemoval: Codable, Equatable, Sendable {
    public var id: UUID
    public var why: SharedRemoval.Why
    public init(id: UUID, why: SharedRemoval.Why) {
        self.id = id
        self.why = why
    }
}
