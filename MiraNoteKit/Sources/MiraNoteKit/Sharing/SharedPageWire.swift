import Foundation

/// Route 13's body.
public struct PageSave: Codable, Equatable, Sendable {
    public var baseVersion: Int
    public var mode: SharedPageMode
    public var doc: SharedPageDoc
    public var snapshotAssetID: UUID?
    /// The saving phone could not draw the page again (a file of a merged
    /// page did not come down): the snapshot is an older one (design.md 2.2).
    public var snapshotStale: Bool
    enum CodingKeys: String, CodingKey {
        case baseVersion = "base_version", mode, doc, snapshotAssetID = "snapshot_asset_id"
        case snapshotStale = "snapshot_stale"
    }
    public init(baseVersion: Int, mode: SharedPageMode, doc: SharedPageDoc, snapshotAssetID: UUID?,
                snapshotStale: Bool = false) {
        self.baseVersion = baseVersion
        self.mode = mode
        self.doc = doc
        self.snapshotAssetID = snapshotAssetID
        self.snapshotStale = snapshotStale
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
    /// The snapshot is older than the doc (api #175's `snapshot_stale`).
    public var snapshotStale: Bool
    /// Who saved this version (api #175's `updated_by`): "Sam saved changes".
    public var updatedBy: String?
    enum CodingKeys: String, CodingKey {
        case id, seq, deleted, mode, authorID = "author_id", version, doc, snapshotAssetID = "snapshot_asset_id"
        case snapshotStale = "snapshot_stale", updatedBy = "updated_by"
    }

    public init(id: UUID, seq: Int, deleted: Bool = false, mode: SharedPageMode? = nil, authorID: String? = nil,
                version: Int? = nil, doc: SharedPageDoc? = nil, snapshotAssetID: UUID? = nil,
                snapshotStale: Bool = false, updatedBy: String? = nil) {
        self.id = id
        self.seq = seq
        self.deleted = deleted
        self.mode = mode
        self.authorID = authorID
        self.version = version
        self.doc = doc
        self.snapshotAssetID = snapshotAssetID
        self.snapshotStale = snapshotStale
        self.updatedBy = updatedBy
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
                  snapshotAssetID: try box.decodeIfPresent(UUID.self, forKey: .snapshotAssetID),
                  snapshotStale: try box.decodeIfPresent(Bool.self, forKey: .snapshotStale) ?? false,
                  updatedBy: try box.decodeIfPresent(String.self, forKey: .updatedBy))
    }
}
