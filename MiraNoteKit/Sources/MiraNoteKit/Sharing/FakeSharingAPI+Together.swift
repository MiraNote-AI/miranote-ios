import Foundation

// MARK: - Route 13 and what leaving does, as the api does them (ios #340)

extension FakeSharingAPI {
    /// Route 13 as api #175 runs it for `saver`, after the suspended check:
    /// a member; a new page takes `ADD_PAGE`; a stored one
    /// `_check_can_edit` (an own page only by its author, a page made
    /// together by anyone who may edit those), its version, then its mode
    /// (409 `mode_mismatch`); then the doc and its authors (`checkDoc`).
    /// A save on a version of a page the server does not have is 404: it
    /// was deleted (ios #340). The page keeps who saved it (`updated_by`)
    /// and whether its snapshot is stale.
    /// `RIGHTS` gives the owner and editors `ADD_PAGE`, `EDIT_OWN_PAGES`
    /// and `EDIT_TOGETHER_PAGES`, and a viewer none of them.
    func savePage(_ pageID: UUID, in collectionID: UUID, save: PageSave, by saver: String) throws -> PageSaved {
        guard let found = collections[collectionID] else { throw refuse(404, .notFound) }
        guard let role = found.members[saver] else { throw refuse(403, .notMember) }
        let stored = found.pages[pageID]
        let edits = role != .viewer
        if let stored {
            let mayEdit = stored.mode == .together || Self.same(stored.authorID, saver)
            guard edits, mayEdit else { throw refuse(403, .forbiddenRole) }
        } else if !edits {
            throw refuse(403, .forbiddenRole)
        } else if save.baseVersion != 0 {
            throw refuse(404, .notFound)
        }
        let current = stored?.version ?? 0
        guard save.baseVersion == current else { throw refuse(409, .versionConflict(currentVersion: current)) }
        let mode = stored?.mode ?? save.mode
        guard save.mode == mode else { throw refuse(409, .other("mode_mismatch")) }
        let author = stored?.authorID ?? saver
        try checkDoc(save, of: pageID, author: author, saver: saver, before: stored?.doc.map(Self.authors))
        let seq = bump(collectionID, page: pageID)
        collections[collectionID]?.pages[pageID] = SharedPageChange(
            id: pageID, seq: seq, mode: mode, authorID: author, version: current + 1, doc: save.doc,
            snapshotAssetID: save.snapshotAssetID, snapshotStale: save.snapshotStale, updatedBy: saver)
        return PageSaved(version: current + 1, seq: seq)
    }

    /// A doc's authors by element id; a key that is not a uuid is left out.
    static func authors(_ doc: SharedPageDoc) -> [UUID: String] {
        Dictionary(doc.authors.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Two user ids are one account: the server compares them as uuids.
    static func same(_ lhs: String?, _ rhs: String?) -> Bool {
        lhs?.lowercased() == rhs?.lowercased()
    }

    /// api #177's `purge_user` in one collection, after the membership
    /// change: `userID`'s own pages go. On each page made together their
    /// elements go (an element without an author is the page author's); a
    /// page they started passes to the member among the other elements'
    /// authors who joined first, and goes when there is none; any other
    /// page left without elements goes. A changed page gets a new version
    /// and loses its snapshot (stale), and the leaver is no longer its
    /// `updated_by`. Each page changed or deleted is a change in
    /// the feed, as is the collection when its cover page went. Files are
    /// not modelled: none is blanked or deleted.
    func purge(_ userID: String, from collectionID: UUID) {
        guard let found = collections[collectionID] else { return }
        for page in found.pages.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            let started = Self.same(page.authorID, userID)
            guard page.mode == .together, var doc = page.doc else {
                if started { deletePage(page.id, in: collectionID) }
                continue
            }
            let authors = Self.authors(doc)
            let author = { (item: CanvasItem) in authors[item.id] ?? page.authorID ?? "" }
            let kept = doc.memory.items.filter { !Self.same(author($0), userID) }
            let removed = kept.count < doc.memory.items.count
            guard started || removed else { continue }
            var heir = page.authorID
            if started {
                heir = earliest(in: found, among: Set(kept.map { author($0).lowercased() }))
            }
            if heir == nil || (removed && kept.isEmpty) {
                deletePage(page.id, in: collectionID)
                continue
            }
            guard removed || heir != page.authorID else { continue }
            let gone = Set(doc.memory.items.map(\.id)).subtracting(kept.map(\.id))
            doc.memory.items = kept
            doc.authors = doc.authors.filter { key, _ in UUID(uuidString: key).map { !gone.contains($0) } ?? true }
            let seq = bump(collectionID, page: page.id)
            collections[collectionID]?.pages[page.id] = SharedPageChange(
                id: page.id, seq: seq, mode: page.mode, authorID: heir, version: (page.version ?? 0) + 1,
                doc: doc, snapshotAssetID: nil, snapshotStale: true,
                updatedBy: Self.same(page.updatedBy, userID) ? nil : page.updatedBy)
        }
    }

    /// The member who joined `collection` first (then the lower id), among
    /// these user ids (lowercased) when given; nil when there is none.
    /// A member the test gave no join time counts as there from the start.
    func earliest(in collection: Collection, among: Set<String>? = nil, roles: Set<SharedRole>? = nil) -> String? {
        collection.members
            .filter { id, role in
                (among?.contains(id.lowercased()) ?? true) && (roles?.contains(role) ?? true)
            }
            .map(\.key)
            .min { lhs, rhs in
                let (left, right) = (collection.joined[lhs] ?? .distantPast, collection.joined[rhs] ?? .distantPast)
                return left == right ? lhs.lowercased() < rhs.lowercased() : left < right
            }
    }

    private func deletePage(_ pageID: UUID, in collectionID: UUID) {
        collections[collectionID]?.pages[pageID] = nil
        _ = bump(collectionID, page: pageID)
        if collections[collectionID]?.coverPageID == pageID {
            collections[collectionID]?.coverPageID = nil
            _ = bump(collectionID, page: nil)
        }
    }
}

// MARK: - Test helpers: another member's save, and a deleted account

extension FakeSharingAPI {
    /// Another member saves a page on their phone: route 13 as `saver`,
    /// with every check `putPage` makes, and no call logged. A file the
    /// server holds (`serverStore`) and no one registered counts as
    /// registered by them for this page.
    @discardableResult
    public func serverPut(page pageID: UUID, in collectionID: UUID, save: PageSave,
                          by saver: String) throws -> PageSaved {
        for item in save.doc.memory.items {
            let kind: SharedAssetUpload.Kind
            let name: String
            switch item.content {
            case .image(let ref): (kind, name) = (.photo, ref.fileName)
            case .sticker(let sticker): (kind, name) = (.sticker, sticker.fileName)
            case .sound(let clip): (kind, name) = (.audio, clip.fileName)
            case .text: continue
            }
            registerStored(name, kind: kind, page: pageID)
        }
        registerStored(save.doc.memory.backgroundFileName, kind: .backdrop, page: pageID)
        return try savePage(pageID, in: collectionID, save: save, by: saver)
    }

    /// Another member opens the stored page, changes it with `edit`, and
    /// saves it on top of its version (`serverPut`): every element the
    /// stored version has keeps its author, and any other is theirs, as
    /// the server wants them. The new version has no snapshot.
    @discardableResult
    public func serverEdit(page pageID: UUID, in collectionID: UUID, by saver: String,
                           _ edit: (inout Memory) -> Void) throws -> PageSaved {
        guard let stored = collections[collectionID]?.pages[pageID], var doc = stored.doc else {
            throw refuse(404, .notFound)
        }
        edit(&doc.memory)
        let before = Self.authors(doc)
        doc.authors = Dictionary(doc.memory.items.map { ($0.id.uuidString, before[$0.id] ?? saver) },
                                 uniquingKeysWith: { first, _ in first })
        let save = PageSave(baseVersion: stored.version ?? 0, mode: stored.mode ?? .own, doc: doc,
                            snapshotAssetID: nil)
        return try serverPut(page: pageID, in: collectionID, save: save, by: saver)
    }

    /// Another member's account is deleted (api #177's `purge_account`):
    /// in each collection they are in, own or wrote to, a collection they
    /// own with no editor left goes; otherwise their pages and elements go
    /// (`purge`), the collection passes to the editor who joined first,
    /// and they leave it. Their name and the caller's block of them go.
    /// The links they made are not modelled.
    public func serverDeleteAccount(_ userID: String) {
        for id in collections.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let found = collections[id], involves(found, userID) else { continue }
            let owned = Self.same(found.ownerID, userID)
            let editors = Set(found.members.keys.filter { !Self.same($0, userID) }.map { $0.lowercased() })
            let heir = owned ? earliest(in: found, among: editors, roles: [.editor]) : nil
            if owned && heir == nil {
                serverDeleteCollection(id)
                continue
            }
            purge(userID, from: id)
            if let heir {
                collections[id]?.ownerID = heir
                collections[id]?.members[heir] = .owner
            }
            collections[id]?.members[userID] = nil
            _ = bump(id, page: nil)
        }
        names[userID] = nil
        blocked.removeAll { Self.same($0, userID) }
    }

    /// `userID` is in the collection, owns it, or wrote a page or element in it.
    private func involves(_ collection: Collection, _ userID: String) -> Bool {
        collection.members[userID] != nil || Self.same(collection.ownerID, userID)
            || collection.pages.values.contains { page in
                Self.same(page.authorID, userID)
                    || page.doc.map { Self.authors($0).values.contains { Self.same($0, userID) } } ?? false
            }
    }

    private func registerStored(_ fileName: String, kind: SharedAssetUpload.Kind, page: UUID) {
        guard let id = UUID(uuidString: String(fileName.prefix(36))), let data = assets[id],
              registered[id] == nil else { return }
        registered[id] = AssetRegistration(assetID: id, pageID: page, kind: kind, contentType: "image/jpeg",
                                           byteSize: data.count, sha256: "")
    }
}
