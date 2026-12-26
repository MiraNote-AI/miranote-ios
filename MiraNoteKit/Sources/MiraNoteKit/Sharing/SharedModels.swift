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
    /// The snapshot is older than `doc`: drawn again at the next save.
    public var snapshotStale: Bool
    /// Who saved `version` (ios #340): "Sam saved changes". Nil when the
    /// server did not say, or before the first save.
    public var updatedBy: String?
    /// A page made together saved here and not yet on the server: the
    /// version and doc that save started from, the merge's base on a 409
    /// (design.md 2.2). Nil for an own page, and once the save is up.
    public var pendingBase: SharedPageBase?
    /// A page made together whose first save has not been answered: the doc
    /// it sent. The server may have it with the reply lost, so it is the
    /// merge's base on that save's 409 (ios #372).
    public var firstSent: SharedPageDoc?

    public init(id: UUID, mode: SharedPageMode = .own, author: String, version: Int = 0, doc: SharedPageDoc,
                status: SharedPageStatus = .synced, lastSeenVersion: Int = 0, snapshotAssetID: UUID? = nil,
                snapshotStale: Bool = false, updatedBy: String? = nil, pendingBase: SharedPageBase? = nil,
                firstSent: SharedPageDoc? = nil) {
        self.id = id
        self.mode = mode
        self.author = author
        self.version = version
        self.doc = doc
        self.status = status
        self.lastSeenVersion = lastSeenVersion
        self.snapshotAssetID = snapshotAssetID
        self.snapshotStale = snapshotStale
        self.updatedBy = updatedBy
        self.pendingBase = pendingBase
        self.firstSent = firstSent
    }

    /// A page written before ios #340 reads with a fresh snapshot.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try box.decode(UUID.self, forKey: .id),
                  mode: try box.decode(SharedPageMode.self, forKey: .mode),
                  author: try box.decode(String.self, forKey: .author),
                  version: try box.decode(Int.self, forKey: .version),
                  doc: try box.decode(SharedPageDoc.self, forKey: .doc),
                  status: try box.decode(SharedPageStatus.self, forKey: .status),
                  lastSeenVersion: try box.decode(Int.self, forKey: .lastSeenVersion),
                  snapshotAssetID: try box.decodeIfPresent(UUID.self, forKey: .snapshotAssetID),
                  snapshotStale: try box.decodeIfPresent(Bool.self, forKey: .snapshotStale) ?? false,
                  updatedBy: try box.decodeIfPresent(String.self, forKey: .updatedBy),
                  pendingBase: try box.decodeIfPresent(SharedPageBase.self, forKey: .pendingBase),
                  firstSent: try box.decodeIfPresent(SharedPageDoc.self, forKey: .firstSent))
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
    /// Edits of pages made together kept on this phone and not saved
    /// (ios #340): the editor's autosave, or left without Save.
    public var drafts: [SharedEditDraft] = []
    /// Edits whose page went before they were saved (deleted or purged):
    /// the app files each in the journal once (ios #340).
    public var rescues: [SharedRescue] = []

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
        drafts = try box.decodeIfPresent([SharedEditDraft].self, forKey: .drafts) ?? []
        rescues = try box.decodeIfPresent([SharedRescue].self, forKey: .rescues) ?? []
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
