import Foundation

/// The editor on a page made together (ios #340, design.md 1.6 and 2.1):
/// Edit opens the page (or the draft kept here) with the version it
/// started from; while it is open the writer's presence is sent and the
/// page is pulled every 10 s; autosave keeps a draft here and uploads
/// nothing; Save queues the page on that base, and a 409 merges it
/// (`SharingEngine+Together`).
extension SharingEngine {
    /// The full editor, for a role that edits pages made together:
    /// owner and editor (api `RIGHTS`, `EDIT_TOGETHER_PAGES`). An own page
    /// is never edited here, and a viewer edits nothing.
    public func canEdit(_ page: SharedPage, in collection: SharedCollection) -> Bool {
        page.mode == .together && (collection.role == .owner || collection.role == .editor)
    }

    /// The draft of the page kept on this phone, if any.
    public func draft(of pageID: UUID) -> SharedEditDraft? {
        library.drafts.first { $0.pageID == pageID }
    }

    /// What Edit opens: the draft kept here, else the page as this phone
    /// holds it. Its base is the server's version that page started from:
    /// the one a save still waiting here started from, else the page's.
    /// Nil when the writer may not edit it.
    public func beginEdit(_ pageID: UUID, in collectionID: UUID) -> SharedEditOpening? {
        guard let collection = library.collection(collectionID),
              let page = collection.pages.first(where: { $0.id == pageID }), canEdit(page, in: collection)
        else { return nil }
        if let draft = draft(of: pageID) {
            return SharedEditOpening(collectionID: collectionID, pageID: pageID, memory: draft.memory,
                                     base: draft.base, fromDraft: true)
        }
        var memory = page.doc.memory
        memory.isDraft = false
        memory.hasBeenSaved = true
        return SharedEditOpening(collectionID: collectionID, pageID: pageID, memory: memory,
                                 base: page.pendingBase ?? SharedPageBase(version: page.version, doc: page.doc),
                                 fromDraft: false)
    }

    /// The editor opened: the page is pulled every 10 s and its files are
    /// kept, and, once the server has it, the writer is said to be editing
    /// it (route 16, every 20 s).
    public func editorOpened(_ opening: SharedEditOpening) {
        openEdit = opening
        rewatch()
        guard library.collection(opening.collectionID)?.pages.first(where: { $0.id == opening.pageID })
            .map({ $0.mode == .together && $0.version > 0 }) == true else { return }
        let sender = presence ?? presenceSender()
        presence = sender
        sender.start(page: opening.pageID, in: opening.collectionID)
    }

    /// The editor closed, saved or not: `editing: false`, and the pulls
    /// go back to what is on screen.
    public func editorClosed() {
        openEdit = nil
        presence?.stop()
        rewatch()
    }

    /// The version the open editor started from has been passed by
    /// someone else's save: who saved it ("" when the server did not
    /// say), else nil. The writer's own saves never count.
    public func savedMeanwhile(_ opening: SharedEditOpening) -> String? {
        guard let page = library.collection(opening.collectionID)?.pages.first(where: { $0.id == opening.pageID }),
              page.version > opening.base.version else { return nil }
        let saver = page.updatedBy ?? ""
        if let me = accountID(), saver.lowercased() == me.lowercased() { return nil }
        return saver
    }

    /// Autosave, and the editor left without Save: the edit stays on this
    /// phone (nothing is uploaded, design.md 2.1), and Edit opens it again.
    public func keepDraft(_ memory: Memory, of opening: SharedEditOpening) {
        let draft = SharedEditDraft(collectionID: opening.collectionID, pageID: opening.pageID,
                                    base: opening.base, memory: memory)
        update {
            $0.drafts.removeAll { $0.pageID == opening.pageID }
            $0.drafts.append(draft)
        }
    }

    /// The draft goes: the edit was emptied back to the page it opened.
    public func dropDraft(of pageID: UUID) {
        guard draft(of: pageID) != nil else { return }
        update { $0.drafts.removeAll { $0.pageID == pageID } }
    }

    /// Save (design.md 2.1): the edit, its new files already in
    /// `Shared/media` (`SharedPageCopier.edit`), goes into the shared
    /// store and the outbox on the version it started from: a save still
    /// waiting here keeps its own base, else the editor's. The draft goes.
    /// A page that went meanwhile is not made again: the edit is kept for
    /// the journal (`rescues`), and it returns false.
    @discardableResult
    public func saveEdit(_ copy: SharedPageCopier.Copy, of opening: SharedEditOpening) -> Bool {
        let pageID = opening.pageID, collectionID = opening.collectionID
        guard let collection = library.collection(collectionID),
              let page = collection.pages.first(where: { $0.id == pageID }) else {
            let rescue = SharedRescue(pageTitle: opening.base.doc.memory.title,
                                      collectionTitle: library.collection(collectionID)?.title ?? "",
                                      memory: copy.page.doc.memory, saved: true)
            update {
                $0.drafts.removeAll { $0.pageID == pageID }
                $0.rescues.append(rescue)
            }
            return false
        }
        let base = page.pendingBase ?? opening.base
        updatePage(pageID, in: collectionID) {
            $0.doc = copy.page.doc
            $0.snapshotAssetID = copy.page.snapshotAssetID ?? $0.snapshotAssetID
            $0.snapshotStale = copy.page.snapshotAssetID == nil
            $0.version = base.version
            $0.pendingBase = base
            $0.status = .pending
        }
        update { $0.drafts.removeAll { $0.pageID == pageID } }
        for file in copy.newFiles { enqueue(.uploadAsset(file), in: collectionID) }
        enqueue(.putPage(pageID: pageID), in: collectionID)
        return true
    }

    /// The next edit whose page went, for the journal; it stays until
    /// `rescued(_:)`.
    public var rescues: [SharedRescue] { library.rescues }

    /// The app filed the edit in the journal (its files copied there):
    /// it goes, and so do its files here that nothing else names.
    public func rescued(_ rescueID: UUID) {
        guard let rescue = library.rescues.first(where: { $0.id == rescueID }) else { return }
        update { $0.rescues.removeAll { $0.id == rescueID } }
        forgetUnused(Set(rescue.memory.imageFileNames + rescue.memory.soundFileNames))
    }

    /// The drafts a delete made here took (`removePage`), given once: the
    /// app forgets the files the editor added to them that no journal
    /// page, favorite or shared file (`namedFiles`) names.
    public func takeDroppedDrafts() -> [Memory] {
        defer { droppedDrafts = [] }
        return droppedDrafts
    }

    /// The toast for a merged save of this page, given once.
    public func takeMergeNotice(for pageID: UUID) -> SharedMergeNotice? {
        guard let index = mergeNotices.firstIndex(where: { $0.pageID == pageID }) else { return nil }
        return mergeNotices.remove(at: index)
    }

    /// A page made together leaves this phone with an edit not yet up (a
    /// save waiting, or a draft): the edit is kept for the journal. The
    /// draft wins over the save: it was opened from it.
    func rescueEdits(of page: SharedPage, in collection: SharedCollection) {
        let draft = draft(of: page.id)
        guard page.mode == .together, draft != nil || page.pendingBase != nil else { return }
        // Named as the others knew it, not as the edit renamed it.
        let title = (page.pendingBase?.doc ?? draft?.base.doc ?? page.doc).memory.title
        let rescue = SharedRescue(pageTitle: title, collectionTitle: collection.title,
                                  memory: draft?.memory ?? page.doc.memory, saved: draft == nil)
        update {
            $0.drafts.removeAll { $0.pageID == page.id }
            $0.rescues.append(rescue)
        }
    }

    /// Files the open editor, the drafts and the edits kept for the
    /// journal still name: not deleted while a page they came from changes.
    var editFiles: Set<String> {
        var names = Set(library.drafts.flatMap { $0.memory.imageFileNames + $0.memory.soundFileNames })
        names.formUnion(library.rescues.flatMap { $0.memory.imageFileNames + $0.memory.soundFileNames })
        if let openEdit { names.formUnion(openEdit.memory.imageFileNames + openEdit.memory.soundFileNames) }
        return names
    }
}
