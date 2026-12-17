import Foundation

// Editing a page made together (ios #340, IOS-6; design.md 1.6, 2.1 and
// 2.2): everyone edits their own copy in the full editor, Save merges it
// with the saves that came first, and an edit whose page went is filed
// in the journal instead of being lost.

/// The server's version of a page made together, and its doc: what an
/// edit started from, so the merge's base.
public struct SharedPageBase: Codable, Equatable, Sendable {
    public var version: Int
    public var doc: SharedPageDoc

    public init(version: Int, doc: SharedPageDoc) {
        self.version = version
        self.doc = doc
    }
}

/// The editor opened on a page made together: the page it edits (a draft
/// kept here, or the page as this phone holds it) and the base its Save
/// merges against.
public struct SharedEditOpening: Equatable, Sendable, Identifiable {
    public var collectionID: UUID
    public var pageID: UUID
    public var memory: Memory
    public var base: SharedPageBase
    /// The editor opens a draft kept on this phone.
    public var fromDraft: Bool

    public var id: UUID { pageID }

    public init(collectionID: UUID, pageID: UUID, memory: Memory, base: SharedPageBase, fromDraft: Bool) {
        self.collectionID = collectionID
        self.pageID = pageID
        self.memory = memory
        self.base = base
        self.fromDraft = fromDraft
    }
}

/// An edit of a page made together kept on this phone and not saved: the
/// editor's autosave, or the editor left without Save. Nobody else sees
/// it; Edit opens it again.
public struct SharedEditDraft: Codable, Equatable, Sendable {
    public var collectionID: UUID
    public var pageID: UUID
    public var base: SharedPageBase
    /// The page as the editor left it. Files it added are still where the
    /// editor wrote them (the journal's folders) until Save moves them.
    public var memory: Memory

    public init(collectionID: UUID, pageID: UUID, base: SharedPageBase, memory: Memory) {
        self.collectionID = collectionID
        self.pageID = pageID
        self.base = base
        self.memory = memory
    }
}

/// An edit whose page went before it was saved (deleted by the owner,
/// purged, or the collection went): the app files it in the journal once
/// and says so. Its files stay in `Shared/media` until then.
public struct SharedRescue: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var pageTitle: String
    public var collectionTitle: String
    public var memory: Memory
    /// Saved here (waiting in the outbox), or a draft.
    public var saved: Bool

    public init(id: UUID = UUID(), pageTitle: String, collectionTitle: String, memory: Memory, saved: Bool) {
        self.id = id
        self.pageTitle = pageTitle
        self.collectionTitle = collectionTitle
        self.memory = memory
        self.saved = saved
    }
}

/// A save of a page made together that merged someone else's (design.md
/// 5.3): "Sam also changed this page. Both changes are kept."
public struct SharedMergeNotice: Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var collectionID: UUID
    public var pageID: UUID
    /// Who else saved meanwhile (`updated_by`), each once, in order; empty
    /// when the server did not say.
    public var savers: [String]

    public init(collectionID: UUID, pageID: UUID, savers: [String]) {
        self.collectionID = collectionID
        self.pageID = pageID
        self.savers = savers
    }
}

extension Memory {
    /// Save's title and body (`CanvasViewModel.composedMemory`) composed
    /// again from the elements: a merge can bring words neither side's
    /// title or body had.
    mutating func recomposeText() {
        let text = PageText.composed(of: items, title: title, body: body)
        title = text.title
        body = text.body
    }
}
