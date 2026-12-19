import Foundation

/// Journal pages copied into shared collections (ios #320, design.md 1.4,
/// 1.8 and 4.5). `origins` maps a journal page to its copies; the journal
/// never learns of them. A copy changes only when the writer taps Update,
/// and deleting the original removes a copy only when they say so.
extension SharingEngine {
    /// `Shared/media`, where a copy's files go (`SharedPageCopier`).
    public var mediaDirectory: URL { store.mediaDirectory }

    /// A journal page's copies that are still here, in the order they were made.
    public func copies(of journalPageID: UUID) -> [SharedOrigin] {
        (library.origins[journalPageID.uuidString] ?? []).filter { copyPage($0) != nil }
    }

    /// The shared page an origin names, if it is still here.
    public func copyPage(_ origin: SharedOrigin) -> SharedPage? {
        library.collection(origin.collectionID)?.pages.first { $0.id == origin.pageID }
    }

    /// The copies the original was saved after (design.md 1.8): the reader
    /// offers Update. A draft offers nothing until it is saved again.
    public func staleCopies(of memory: Memory) -> [SharedOrigin] {
        guard !memory.isDraft, let saved = memory.savedAt else { return [] }
        return copies(of: memory.id).filter { saved > ($0.copiedSavedAt ?? .distantPast) }
    }

    /// Queues a copy of `original` (`SharedPageCopier`) in a collection,
    /// or a page started there (`original` nil: no journal page, no origin):
    /// it shows at once as uploading, and goes through the outbox, its new
    /// files first. A copy of a page already in that collection replaces
    /// it (Update): a new version of the same page that starts afresh. Its
    /// waiting or stopped save and the uploads of files it no longer names
    /// are given up, so the new save goes after the new files; a stopped
    /// upload of a file it still names is tried again; the files it no
    /// longer names are forgotten. False when the collection is gone; the
    /// copy's files are then the caller's to discard.
    @discardableResult
    public func add(_ copy: SharedPageCopier.Copy, of original: Memory?, to collectionID: UUID) -> Bool {
        guard let collection = library.collection(collectionID) else { return false }
        let pageID = copy.page.id
        let old = collection.pages.first { $0.id == pageID }
        if old != nil {
            let named = Set(Self.files(copy.page))
            let mine = { (operation: OutboxOperation) in
                operation.collectionID == collectionID && operation.pageID == pageID && operation.id != self.inFlight
            }
            update {
                $0.outbox.removeAll { operation in
                    guard mine(operation) else { return false }
                    switch operation.kind {
                    case .uploadAsset(let upload): return !named.contains(upload.fileName)
                    case .putPage: return true
                    default: return operation.failure != nil
                    }
                }
                for index in $0.outbox.indices where mine($0.outbox[index]) {
                    $0.outbox[index].failure = nil
                    $0.outbox[index].attempts = 0
                    $0.outbox[index].notBefore = nil
                }
            }
        }
        savePage(copy.page, newFiles: copy.newFiles, in: collectionID)
        if let original { record(original, copiedTo: pageID, in: collectionID) }
        if let old { forgetUnused(Set(Self.files(old)).subtracting(Self.files(copy.page))) }
        return true
    }

    private func record(_ original: Memory, copiedTo pageID: UUID, in collectionID: UUID) {
        update {
            var origins = $0.origins[original.id.uuidString] ?? []
            origins.removeAll { $0.collectionID == collectionID && $0.pageID == pageID }
            origins.append(SharedOrigin(collectionID: collectionID, pageID: pageID, copiedSavedAt: original.savedAt))
            $0.origins[original.id.uuidString] = origins
        }
    }

    /// "Remove there too" (design.md 1.8): every copy of the journal page
    /// leaves its collection. A copy the server has is deleted there
    /// through the outbox; one never sent just goes.
    public func removeCopies(of journalPageID: UUID) {
        for origin in library.origins[journalPageID.uuidString] ?? [] {
            removePage(origin.pageID, in: origin.collectionID)
        }
        update { $0.origins[journalPageID.uuidString] = nil }
    }

    /// Takes a page out of a collection: the writer's own, or for the
    /// owner anyone's (ios #321; another's page has no writes waiting
    /// here). Its waiting writes go, so do the origins that name it, and a
    /// delete is queued if the server has it or is getting it. The
    /// writer's draft of it goes too, with the files only that draft named
    /// (ios #350): they chose to remove the page. (A page that goes any
    /// other way keeps the draft for the journal, `rescueEdits`.) The
    /// draft's own new files are in the journal's folders: the app forgets
    /// them (`takeDroppedDrafts`). Callers check the right first
    /// (`deletePage`).
    public func removePage(_ pageID: UUID, in collectionID: UUID) {
        guard let index = library.collections.firstIndex(where: { $0.id == collectionID }),
              let page = library.collections[index].pages.first(where: { $0.id == pageID }) else { return }
        let sending = library.outbox.contains { $0.id == inFlight && $0.pageID == pageID }
        let draft = draft(of: pageID)
        update {
            $0.collections[index].pages.removeAll { $0.id == pageID }
            $0.outbox.removeAll { $0.collectionID == collectionID && $0.pageID == pageID && $0.id != inFlight }
            $0.forgetOrigins { $0.collectionID == collectionID && $0.pageID == pageID }
            $0.drafts.removeAll { $0.pageID == pageID }
        }
        if page.version > 0 || sending { enqueue(.deletePage(pageID: pageID), in: collectionID) }
        var files = Set(Self.files(page))
        if let draft {
            files.formUnion(draft.memory.imageFileNames + draft.memory.soundFileNames)
            droppedDrafts.append(draft.memory)
        }
        forgetUnused(files)
    }
}
