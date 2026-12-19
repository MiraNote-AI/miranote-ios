import Foundation

/// The on-screen pulls (design.md 5.1): every 15 s while a shared
/// collection is on screen, every 10 s while a page made together is open
/// in the reader (design.md 1.6, step 5), so another member's saves and
/// presence show while the writer looks. One loop serves both, at the
/// shorter interval that applies; nothing runs while the app is not in
/// front. Each is the ordinary pull: one `POST /shared/sync` with every
/// cursor, which carries the `editing` rows that no page route has.
extension SharingEngine {
    static let watchInterval: TimeInterval = 15
    static let readerInterval: TimeInterval = 10

    /// A shared collection on screen; nil: it went.
    public func watch(_ collectionID: UUID?) {
        watchedCollection = collectionID
        rewatch()
    }

    /// A page open in the reader; nil: the reader closed. Only a page
    /// made together is pulled for (every 10 s).
    public func read(_ pageID: UUID?, in collectionID: UUID) {
        readerPage = pageID.map { (page: $0, collection: collectionID) }
        rewatch()
    }

    /// The app came to the front (true) or left it (false): the
    /// on-screen pulls stop meanwhile and start again with it.
    public func setInFront(_ front: Bool) {
        guard front != inFront else { return }
        inFront = front
        rewatch()
    }

    /// Every on-screen pull stops (nothing shared is left here).
    func stopWatching() {
        watchedCollection = nil
        readerPage = nil
        openEdit = nil
        rewatch()
    }

    /// The interval what is on screen asks for, and why; nil: none. The
    /// editor open on a page made together pulls at the reader's pace, so
    /// it learns of other saves (ios #340).
    var watchPace: (interval: TimeInterval, reason: PullReason)? {
        guard inFront else { return nil }
        let together = { (page: UUID, collection: UUID) in
            self.library.collection(collection)?.pages.first(where: { $0.id == page })?.mode == .together
        }
        if let readerPage, together(readerPage.page, readerPage.collection) {
            return (Self.readerInterval, .pageOnScreen)
        }
        if let openEdit, together(openEdit.pageID, openEdit.collectionID) {
            return (Self.readerInterval, .pageOnScreen)
        }
        return watchedCollection == nil ? nil : (Self.watchInterval, .collectionOnScreen)
    }

    /// Starts the loop again at the pace what is on screen now asks for;
    /// it waits a whole interval before its first pull.
    func rewatch() {
        watching?.cancel()
        watching = nil
        guard let pace = watchPace else { return }
        watching = Task { [weak self, sleep] in
            while !Task.isCancelled {
                guard (try? await sleep(pace.interval)) != nil, !Task.isCancelled else { return }
                await self?.pull(pace.reason)
            }
        }
    }
}
