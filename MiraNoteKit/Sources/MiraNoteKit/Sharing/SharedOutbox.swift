import Foundation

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
    /// A save of a page made together that merged three times and met a
    /// newer save each time (design.md 2.2): it waits, and its card says
    /// "Couldn't save yet. Will try again." (ios #340).
    public var conflicted: Bool?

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

    /// A page's route 13.
    var isPageSave: Bool {
        if case .putPage = kind { return true }
        return false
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
