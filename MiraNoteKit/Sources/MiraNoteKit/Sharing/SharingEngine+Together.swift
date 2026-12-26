import Foundation

/// A save of a page made together (ios #340, design.md 2.1 and 2.2).
/// Route 13 with the version the edit started from; on 409
/// `version_conflict`:
///
/// 1. the page as the server has it now (route 14) is `theirs`;
/// 2. its files that are not here come down;
/// 3. `SharedPageMerge` merges base, mine and theirs; an element mine
///    added on the spot of one theirs added moves to the editor's next free
///    spot (`SharedPagePlacement`); the title and body are composed again
///    from the merged elements;
/// 4. the merged page is drawn again; with a file missing, the old
///    snapshot stays and goes as `snapshot_stale`;
/// 5. it is saved on theirs's version, which is the new base.
///
/// At most three merges per attempt: after them the save waits in the
/// outbox ("Couldn't save yet. Will try again.") and the next attempt
/// merges again. Nothing is dropped.
extension SharingEngine {
    static let mergeRounds = 3

    /// A new page's first save keeps the doc it sends before it goes, and
    /// says whether it was kept just now. An older build kept none: a save
    /// it tried may be up, and what it sent is the doc an edit made since
    /// started from.
    private func keepFirstSent(_ pageID: UUID, in collectionID: UUID) -> Bool {
        guard let page = library.collection(collectionID)?.pages.first(where: { $0.id == pageID }),
              page.version == 0, page.lastSeenVersion == 0, page.firstSent == nil else { return false }
        let tried = library.outbox.contains { $0.id == inFlight && ($0.attempts > 0 || $0.conflicted == true) }
        updatePage(pageID, in: collectionID) {
            $0.firstSent = tried ? Self.oldestDoc(page) : page.doc
        }
        return true
    }

    /// The page as it was before the edits waiting here, if any.
    private static func oldestDoc(_ page: SharedPage) -> SharedPageDoc {
        page.pendingBase?.doc ?? page.doc
    }

    func sendTogether(_ pageID: UUID, in collectionID: UUID) async throws {
        let firstSend = keepFirstSent(pageID, in: collectionID)
        for round in 0...Self.mergeRounds {
            guard let page = library.collection(collectionID)?.pages.first(where: { $0.id == pageID }) else { return }
            let save = PageSave(baseVersion: page.version, mode: .together, doc: page.doc,
                                snapshotAssetID: page.snapshotAssetID, snapshotStale: page.snapshotStale)
            do {
                let saved = try await api.putPage(pageID, in: collectionID, save: save)
                savedTogether(page, as: saved, in: collectionID)
                return
            } catch {
                guard case .refused(_, .versionConflict, _) = SharingError(error), round < Self.mergeRounds else {
                    throw error
                }
                // Up before this build ever sent it: an older one did, and
                // was stopped before it counted the try.
                if firstSend, round == 0 {
                    updatePage(pageID, in: collectionID) { $0.firstSent = Self.oldestDoc(page) }
                }
            }
            try await mergeWithServer(pageID, in: collectionID)
        }
    }

    /// The save is up: its version is this phone's, the base goes (an edit
    /// saved meanwhile waits on what this one sent), and a save that merged
    /// someone else's says so once.
    private func savedTogether(_ page: SharedPage, as saved: PageSaved, in collectionID: UUID) {
        let me = accountID()
        let editWaits = library.outbox.contains { $0.pageID == page.id && $0.isPageSave && $0.id != inFlight }
        updatePage(page.id, in: collectionID) {
            $0.version = max($0.version, saved.version)
            $0.lastSeenVersion = max($0.lastSeenVersion, saved.version)
            $0.pendingBase = editWaits ? SharedPageBase(version: saved.version, doc: page.doc) : nil
            $0.firstSent = nil
            $0.updatedBy = me
        }
        if let savers = mergedSavers.removeValue(forKey: page.id) {
            let named = savers.filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            mergeNotices.append(SharedMergeNotice(collectionID: collectionID, pageID: page.id, savers: named))
        }
        forgetUnused(Set((page.pendingBase?.doc.fileNames ?? []) + (page.firstSent?.fileNames ?? [])))
    }

    /// Steps 1 to 4: the merged page replaces this phone's, on theirs's
    /// version, with theirs as its base.
    private func mergeWithServer(_ pageID: UUID, in collectionID: UUID) async throws {
        let theirs = try await api.page(pageID, in: collectionID)
        guard let me = accountID() else { throw SharingError.signedOut }
        guard let theirsDoc = theirs.doc, let theirsVersion = theirs.version,
              let page = library.collection(collectionID)?.pages.first(where: { $0.id == pageID }) else { return }
        let base = page.firstSent ?? page.pendingBase?.doc ?? SharedPageDoc(memory: Memory(id: pageID))
        var result = SharedPageMerge.merge(base: base, mine: page.doc, theirs: theirsDoc, saver: me)
        result.doc = SharedPagePlacement.separate(result.doc, base: base, mine: page.doc, theirs: theirsDoc).doc
        result.doc.memory.recomposeText()
        if result.theirsChanged, !Self.sameUser(theirs.updatedBy, me) {
            mergedSavers[pageID, default: []].append(theirs.updatedBy ?? "")
        }
        await download(result.newFileNames, in: collectionID)
        let oldSnapshot = page.snapshotAssetID ?? theirs.snapshotAssetID
        updatePage(pageID, in: collectionID) {
            $0.doc = result.doc
            $0.version = theirsVersion
            $0.pendingBase = SharedPageBase(version: theirsVersion, doc: theirsDoc)
            $0.firstSent = nil
            $0.snapshotAssetID = oldSnapshot
            $0.snapshotStale = true
            $0.updatedBy = theirs.updatedBy
        }
        guard result.doc.fileNames.allSatisfy(store.hasMedia),
              let snapshot = try await drawSnapshot(of: result.doc.memory, pageID: pageID, in: collectionID)
        else { return }
        updatePage(pageID, in: collectionID) {
            $0.snapshotAssetID = snapshot
            $0.snapshotStale = false
        }
        forgetUnused(Set([oldSnapshot.map { "\($0.uuidString).jpg" }].compactMap { $0 }))
    }

    /// The merged page drawn (`snapshots`), cleaned and sent before the
    /// page names it; nil when it cannot be drawn.
    private func drawSnapshot(of memory: Memory, pageID: UUID, in collectionID: UUID) async throws -> UUID? {
        guard let jpeg = snapshots?(memory), let clean = SharedImageCleaning.clean(jpeg, jpegOnly: true),
              clean.data.count <= SharedLimits.server.snapshotBytes else { return nil }
        let id = UUID()
        let upload = SharedAssetUpload(assetID: id, pageID: pageID, kind: .snapshot, contentType: clean.contentType,
                                       fileName: "\(id.uuidString).jpg")
        try store.saveMedia(clean.data, fileName: upload.fileName)
        do {
            try await sendFile(upload, in: collectionID)
        } catch {
            store.deleteMedia(upload.fileName)
            throw error
        }
        return id
    }

    /// The page a save was for is gone from the server (404 on a page it
    /// had): it is not made again. It leaves this phone, a page made
    /// together keeping the writer's edit for the journal (`rescues`); an
    /// own page's journal original is untouched.
    func pageGone(_ pageID: UUID, in collectionID: UUID) {
        guard let index = library.collections.firstIndex(where: { $0.id == collectionID }),
              let page = library.collections[index].pages.first(where: { $0.id == pageID }) else { return }
        rescueEdits(of: page, in: library.collections[index])
        mergedSavers[pageID] = nil
        var files = Set(Self.files(page))
        for operation in library.outbox where operation.pageID == pageID {
            if case .uploadAsset(let upload) = operation.kind { files.insert(upload.fileName) }
        }
        update {
            $0.collections[index].pages.removeAll { $0.id == pageID }
            $0.outbox.removeAll { $0.pageID == pageID && $0.id != inFlight }
            $0.forgetOrigins { $0.collectionID == collectionID && $0.pageID == pageID }
        }
        forgetUnused(files)
    }

    static func sameUser(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return false }
        return lhs.lowercased() == rhs.lowercased()
    }
}
