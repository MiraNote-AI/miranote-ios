import Foundation

// Shared collections on the phone (collaboration v0, ios #316, design.md
// 4.4): what `Documents/Shared/shared.json` holds. Kept apart from the
// journal's `collections.json`, which never holds a shared page and never
// syncs.

/// A member's rights in one shared collection (design.md 3).
public enum SharedRole: String, Codable, Equatable, Sendable {
    case owner, editor, viewer

    /// Owner and editors add pages and share the existing links.
    public var canAdd: Bool { self != .viewer }
}

/// `own`: one author. `together`: every editor of the collection edits it
/// (ios #239, after v0). The field is kept now so a page saved by a later
/// build reads the same.
public enum SharedPageMode: String, Codable, Equatable, Sendable {
    case own, together
}

public struct SharedMember: Codable, Equatable, Sendable, Identifiable {
    public var userID: String
    public var displayName: String?
    public var role: SharedRole
    /// When they joined, for the members list's "Joined Dec 9"; nil when
    /// the answer did not say (route 6 sends it; the sync, api #176, may).
    public var joinedAt: Date?

    public var id: String { userID }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", displayName = "display_name", role, joinedAt = "joined_at"
    }

    public init(userID: String, displayName: String? = nil, role: SharedRole, joinedAt: Date? = nil) {
        self.userID = userID
        self.displayName = displayName
        self.role = role
        self.joinedAt = joinedAt
    }
}

/// The page document (design.md 4.2): the app's `Memory` without its
/// local-only fields, and each element's author.
public struct SharedPageDoc: Codable, Equatable, Sendable {
    public static let currentFormat = 1

    public var format: Int
    public var memory: Memory
    /// Element id (uuid string) to the user id who added it. Outside
    /// `items`, because `CanvasItem`'s decoder would drop an unknown key.
    public var authors: [String: String]

    public init(memory: Memory, authors: [String: String] = [:], format: Int = SharedPageDoc.currentFormat) {
        self.format = format
        self.memory = memory
        self.authors = authors
    }

    /// Every file the page names, as `<asset_id>.<ext>`: photos, stickers,
    /// the backdrop and voice clips.
    public var fileNames: [String] {
        memory.imageFileNames + memory.soundFileNames
    }

    /// Its size as the server counts it (api #175): compact UTF-8 JSON,
    /// as sent. Slashes unescaped, as Python writes them.
    public var compactSize: Int {
        let encoder = SharingJSON.encoder
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(self).count) ?? .max
    }
}

/// One presence row of a sync answer (route 16, api #176): someone is
/// editing a page, until a time on the server's clock (45 s after their
/// last `editing: true`).
public struct SharedEditing: Codable, Equatable, Sendable {
    public var pageID: UUID
    public var userID: String
    public var until: Date
    enum CodingKeys: String, CodingKey { case pageID = "page_id", userID = "user_id", until }
    public init(pageID: UUID, userID: String, until: Date) {
        self.pageID = pageID
        self.userID = userID
        self.until = until
    }
}

/// Where a page stands against the server, for its card (design.md 5.3).
public enum SharedPageStatus: Codable, Equatable, Sendable {
    /// What the server has.
    case synced
    /// Saved here, waiting in the outbox.
    case pending
    /// The server refused it: the reason code, kept for the card.
    case failed(reason: String)
}

public struct SharedPage: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var mode: SharedPageMode
    /// The creator's user id: "Added by" and delete rights.
    public var author: String
    /// The server's version; 0 until the first save reaches it.
    public var version: Int
    public var doc: SharedPageDoc
    public var status: SharedPageStatus
    /// The version this phone last opened: later ones are new to the reader.
    public var lastSeenVersion: Int
    /// The page drawn as an image, for cards and the web preview.
    public var snapshotAssetID: UUID?

    public init(id: UUID, mode: SharedPageMode = .own, author: String, version: Int = 0, doc: SharedPageDoc,
                status: SharedPageStatus = .synced, lastSeenVersion: Int = 0, snapshotAssetID: UUID? = nil) {
        self.id = id
        self.mode = mode
        self.author = author
        self.version = version
        self.doc = doc
        self.status = status
        self.lastSeenVersion = lastSeenVersion
        self.snapshotAssetID = snapshotAssetID
    }

    /// The snapshot's file in `Shared/media`. Snapshots are JPEG.
    public var snapshotFileName: String? {
        snapshotAssetID.map { "\($0.uuidString).jpg" }
    }
}

public struct SharedCollection: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var ownerID: String
    public var coverPageID: UUID?
    /// This account's role.
    public var role: SharedRole
    public var members: [SharedMember]
    /// The last change number (`seq`) applied here: the sync cursor.
    public var cursor: Int
    public var pages: [SharedPage]

    public init(id: UUID, title: String, ownerID: String, coverPageID: UUID? = nil, role: SharedRole,
                members: [SharedMember] = [], cursor: Int = 0, pages: [SharedPage] = []) {
        self.id = id
        self.title = title
        self.ownerID = ownerID
        self.coverPageID = coverPageID
        self.role = role
        self.members = members
        self.cursor = cursor
        self.pages = pages
    }
}

/// A shared copy of a journal page (design.md 4.5): the original stays in
/// the journal, which never learns of the copy.
public struct SharedOrigin: Codable, Equatable, Sendable {
    public var collectionID: UUID
    public var pageID: UUID
    /// The original's `savedAt` when it was copied: a later save there
    /// offers Update.
    public var copiedSavedAt: Date?

    public init(collectionID: UUID, pageID: UUID, copiedSavedAt: Date?) {
        self.collectionID = collectionID
        self.pageID = pageID
        self.copiedSavedAt = copiedSavedAt
    }
}

/// A collection this account is no longer in (sync's `removed`), kept for
/// Home's one-time notice (design.md 5.3).
public struct SharedRemoval: Codable, Equatable, Sendable {
    public enum Why: String, Codable, Sendable {
        case left, removed, deleted
    }

    public var collectionID: UUID
    public var title: String
    public var why: Why
    /// The owner's name when it left this phone: "Ann deleted Lisbon".
    public var ownerName: String?

    public init(collectionID: UUID, title: String, why: Why, ownerName: String? = nil) {
        self.collectionID = collectionID
        self.title = title
        self.why = why
        self.ownerName = ownerName
    }
}

/// Everything `shared.json` holds.
public struct SharedLibrary: Codable, Equatable, Sendable {
    /// The user id this library belongs to; nil until the first sharing
    /// action. Another account signing in starts empty.
    public var accountID: String?
    public var collections: [SharedCollection]
    /// Writes waiting for the server, oldest first (design.md 5.2).
    public var outbox: [OutboxOperation]
    /// Journal page id (uuid string) to its shared copies.
    public var origins: [String: [SharedOrigin]]
    /// Removals not yet shown.
    public var removals: [SharedRemoval]
    /// The name others see (design.md 1.1), once given on this phone:
    /// the first share asks for it until then (ios #317).
    public var displayName: String?
    /// People this account blocked (design.md 11, ios #322): their pages
    /// and elements are hidden everywhere. Each sync's `blocked_user_ids`
    /// replaces it.
    public var blockedUserIDs: Set<String>

    public init(accountID: String? = nil, collections: [SharedCollection] = [], outbox: [OutboxOperation] = [],
                origins: [String: [SharedOrigin]] = [:], removals: [SharedRemoval] = [], displayName: String? = nil,
                blockedUserIDs: Set<String> = []) {
        self.accountID = accountID
        self.collections = collections
        self.outbox = outbox
        self.origins = origins
        self.removals = removals
        self.displayName = displayName
        self.blockedUserIDs = blockedUserIDs
    }

    /// A `shared.json` written before a field was added reads with that
    /// field empty, not as unreadable.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(accountID: try box.decodeIfPresent(String.self, forKey: .accountID),
                  collections: try box.decode([SharedCollection].self, forKey: .collections),
                  outbox: try box.decode([OutboxOperation].self, forKey: .outbox),
                  origins: try box.decode([String: [SharedOrigin]].self, forKey: .origins),
                  removals: try box.decode([SharedRemoval].self, forKey: .removals),
                  displayName: try box.decodeIfPresent(String.self, forKey: .displayName),
                  blockedUserIDs: try box.decodeIfPresent(Set<String>.self, forKey: .blockedUserIDs) ?? [])
    }

    public func collection(_ id: UUID) -> SharedCollection? {
        collections.first { $0.id == id }
    }

    /// Forgets the copies `matching` names: their page or their collection
    /// left this phone.
    mutating func forgetOrigins(_ matching: (SharedOrigin) -> Bool) {
        for key in origins.keys {
            origins[key]?.removeAll(where: matching)
            if origins[key]?.isEmpty == true { origins[key] = nil }
        }
    }
}

// MARK: - The outbox

/// A file to send before the page that names it (design.md 6.2 route 17).
public struct SharedAssetUpload: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case photo, sticker, backdrop, audio, snapshot
    }

    public var assetID: UUID
    public var pageID: UUID?
    public var kind: Kind
    public var contentType: String
    /// `<asset_id>.<ext>` in `Shared/media`.
    public var fileName: String

    public init(assetID: UUID, pageID: UUID?, kind: Kind, contentType: String, fileName: String) {
        self.assetID = assetID
        self.pageID = pageID
        self.kind = kind
        self.contentType = contentType
        self.fileName = fileName
    }
}

/// One write waiting for the server. Every id in it is made on the phone,
/// so sending it again repeats the same PUT: retries need no idempotency
/// table (design.md 5.2).
public struct OutboxOperation: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: Codable, Equatable, Sendable {
        case createCollection(title: String)
        case renameCollection(title: String)
        case deleteCollection
        case uploadAsset(SharedAssetUpload)
        /// The page as the store holds it when the operation is sent.
        case putPage(pageID: UUID)
        case deletePage(pageID: UUID)
        /// `DELETE members/{me}`.
        case leave
        case setRole(userID: String, role: SharedRole)
        case removeMember(userID: String)
        case transferOwner(userID: String)
        case setProfile(displayName: String)
    }

    public let id: UUID
    /// nil for the account's own profile.
    public var collectionID: UUID?
    public var kind: Kind
    /// Failed tries so far (network errors and 5xx).
    public var attempts: Int
    /// Not sent again before this time (backoff).
    public var notBefore: Date?
    /// Set when the server refused it for good (a 4xx): the queue skips it
    /// and the reason shows on the item.
    public var failure: SharingFailure?
    /// The collection's title when a leave or delete took it off this
    /// phone (ios #321): a refusal's alert still names it.
    public var title: String?

    public init(id: UUID = UUID(), collectionID: UUID?, kind: Kind, attempts: Int = 0,
                notBefore: Date? = nil, failure: SharingFailure? = nil, title: String? = nil) {
        self.id = id
        self.collectionID = collectionID
        self.kind = kind
        self.attempts = attempts
        self.notBefore = notBefore
        self.failure = failure
        self.title = title
    }

    /// The page the operation is about, if any.
    public var pageID: UUID? {
        switch kind {
        case .putPage(let id), .deletePage(let id): return id
        case .uploadAsset(let upload): return upload.pageID
        default: return nil
        }
    }

    /// Deleting or leaving: a 404 means it is done already.
    var isRemoval: Bool {
        switch kind {
        case .deletePage, .deleteCollection, .leave, .removeMember: return true
        default: return false
        }
    }

    /// About the whole collection: if it stops, nothing after it in that
    /// collection can go. A stopped handover holds back the owner's leave
    /// queued after it (ios #321).
    public var isCollectionWide: Bool {
        switch kind {
        case .createCollection, .renameCollection, .deleteCollection, .leave, .transferOwner: return true
        default: return false
        }
    }

    /// The other member a role change, removal or handover is about.
    public var memberID: String? { kind.memberID }
}

extension OutboxOperation.Kind {
    /// The other member a role change, removal or handover is about.
    public var memberID: String? {
        switch self {
        case .setRole(let userID, _), .removeMember(let userID), .transferOwner(let userID): return userID
        default: return nil
        }
    }
}

/// Why the server refused an operation for good.
public struct SharingFailure: Codable, Equatable, Sendable {
    public var status: Int
    /// The server's `reason`, or a local one (`file_missing`).
    public var reason: String
    public var detail: String?

    public init(status: Int, reason: String, detail: String? = nil) {
        self.status = status
        self.reason = reason
        self.detail = detail
    }
}
