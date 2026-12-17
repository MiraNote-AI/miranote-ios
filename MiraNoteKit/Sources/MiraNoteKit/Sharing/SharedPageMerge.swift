import Foundation

/// The merge on save for pages made together (ios #340, IOS-6; design.md
/// 2.2). The saver edited `mine` from `base`; meanwhile another save made
/// `theirs`, the version the server now holds (its 409 answer). The
/// result goes on top of `theirs`. Pure: no store, files or network.
///
/// - Elements are matched by `CanvasItem.id`. One side's change or add is
///   kept; when both changed an element, mine wins (the later save); an
///   edit beats a delete, on either side.
/// - Page fields follow the same rule one field at a time; a backdrop and
///   its description travel as a pair.
/// - Elements are ordered by `zIndex`, then id.
/// - Authors as api #175's `check_authors` wants them on top of `theirs`:
///   an element theirs names keeps that author; any other element,
///   including one mine brings back after theirs deleted it, is the saver's.
public enum SharedPageMerge {
    /// A page field, or a pair of fields that travel together.
    public enum Field: String, CaseIterable, Sendable {
        /// Save composes the title from the page's most prominent words and
        /// the body from the others: each follows its own elements, so the
        /// two merge apart.
        case title, body
        case memoryDate
        case createdAt
        /// `backgroundFileName` with `backgroundSummary`, which says what
        /// that painting shows.
        case backdrop
        case paper
        case pageColor
    }

    /// The merged page, and what the merge did to it.
    public struct Result: Equatable, Sendable {
        public var doc: SharedPageDoc
        /// Theirs changed something since base: an element or a page field.
        /// "Sam also changed this page. Both changes are kept."
        public var theirsChanged: Bool
        /// Elements as theirs has them: added or changed there, and left
        /// alone here -- or deleted here, as an edit beats a delete.
        public var fromTheirs: [UUID]
        /// Of those, the ones mine had deleted.
        public var restored: [UUID]
        /// Changed on both sides, or added on both under one id: mine kept.
        public var changedOnBoth: [UUID]
        /// Deleted by theirs, changed by mine: kept, and the saver's now.
        public var revived: [UUID]
        /// Deleted by theirs, left alone by mine: gone.
        public var deletedByTheirs: [UUID]
        /// Page fields taken from theirs.
        public var fieldsFromTheirs: [Field]
        /// Files the merged page names that mine did not: the caller
        /// fetches the missing ones before it renders a snapshot.
        public var newFileNames: [String]

        /// Every file the merged page names.
        public var fileNames: [String] { doc.fileNames }
    }

    /// Which side an element comes from, or none.
    enum Pick: Equatable { case mine, theirs, none }

    /// Design.md 2.2's table for one element id; nil is "not on that side".
    static func pick(base: CanvasItem?, mine: CanvasItem?, theirs: CanvasItem?) -> Pick {
        guard let base else { return mine != nil ? .mine : .theirs }  // added, on one side or both
        if mine == nil { return theirs == nil || theirs == base ? .none : .theirs }  // an edit beats my delete
        if mine == base { return theirs == nil ? .none : .theirs }  // theirs's change or delete stands
        return .mine  // mine changed it: kept whatever theirs did
    }

    public static func merge(base: SharedPageDoc, mine: SharedPageDoc, theirs: SharedPageDoc,
                             saver: String) -> Result {
        var result = Result(doc: mine, theirsChanged: false, fromTheirs: [], restored: [], changedOnBoth: [],
                            revived: [], deletedByTheirs: [], fieldsFromTheirs: [], newFileNames: [])
        let items = elements(base: base.memory.items, mine: mine.memory.items, theirs: theirs.memory.items,
                             into: &result)
        fields(base: base.memory, mine: mine.memory, theirs: theirs.memory, into: &result)
        result.doc.memory.items = items
        let stored = authors(theirs)
        result.doc.authors = Dictionary(items.map { ($0.id.uuidString, stored[$0.id] ?? saver) },
                                        uniquingKeysWith: { first, _ in first })
        let known = Set(mine.fileNames)
        result.newFileNames = ordered(result.fileNames.filter { !known.contains($0) })
        return result
    }

    // MARK: Elements

    private static func elements(base: [CanvasItem], mine: [CanvasItem], theirs: [CanvasItem],
                                 into result: inout Result) -> [CanvasItem] {
        let (was, here, there) = (byID(base), byID(mine), byID(theirs))
        let ids = ordered(base.map(\.id) + mine.map(\.id) + theirs.map(\.id))
        var merged: [CanvasItem] = []
        for id in ids {
            let sides = Sides(base: was[id], mine: here[id], theirs: there[id])
            let picked = pick(base: sides.base, mine: sides.mine, theirs: sides.theirs)
            note(picked, id, sides, in: &result)
            if let kept = picked == .mine ? sides.mine : picked == .theirs ? sides.theirs : nil {
                merged.append(kept)
            }
        }
        return merged.sorted { ($0.zIndex, $0.id.uuidString) < ($1.zIndex, $1.id.uuidString) }
    }

    /// One element id on each side; nil where that side has no such element.
    private struct Sides {
        let base: CanvasItem?
        let mine: CanvasItem?
        let theirs: CanvasItem?
    }

    /// What picking `picked` for element `id` did, for the caller.
    private static func note(_ picked: Pick, _ id: UUID, _ sides: Sides, in result: inout Result) {
        let (old, new, other) = (sides.base, sides.mine, sides.theirs)
        if other != old { result.theirsChanged = true }
        switch picked {
        case .mine:
            if other == nil, old != nil { result.revived.append(id) }
            if let other, other != new, other != old { result.changedOnBoth.append(id) }
        case .theirs:
            guard other != old else { return }
            result.fromTheirs.append(id)
            if new == nil { result.restored.append(id) }
        case .none:
            if new != nil { result.deletedByTheirs.append(id) }
        }
    }

    // MARK: Page fields

    private struct Backdrop: Equatable {
        var fileName: String
        var summary: String
    }

    private static func fields(base: Memory, mine: Memory, theirs: Memory, into result: inout Result) {
        var merged = result.doc.memory
        func take<Value>(_ field: Field, _ get: (Memory) -> Value, _ set: (inout Memory, Value) -> Void,
                         same: (Value, Value) -> Bool) {
            let (old, new, other) = (get(base), get(mine), get(theirs))
            let theirsChanged = !same(other, old)
            if theirsChanged { result.theirsChanged = true }
            guard same(new, old), theirsChanged else { return }
            set(&merged, other)
            result.fieldsFromTheirs.append(field)
        }
        take(.title, \.title, { $0.title = $1 }, same: ==)
        take(.body, \.body, { $0.body = $1 }, same: ==)
        take(.memoryDate, \.memoryDate, { $0.memoryDate = $1 }, same: sameInstant)
        take(.createdAt, \.createdAt, { $0.createdAt = $1 }, same: sameInstant)
        take(.backdrop, { Backdrop(fileName: $0.backgroundFileName, summary: $0.backgroundSummary) },
             { $0.backgroundFileName = $1.fileName; $0.backgroundSummary = $1.summary }, same: ==)
        take(.paper, \.paper, { $0.paper = $1 }, same: ==)
        take(.pageColor, \.pageColorName, { $0.pageColorName = $1 }, same: ==)
        result.doc.memory = merged
    }

    /// Dates travel as ISO 8601 with milliseconds: closer than that is
    /// one instant.
    private static func sameInstant(_ lhs: Date, _ rhs: Date) -> Bool {
        abs(lhs.timeIntervalSince(rhs)) < 0.001
    }

    // MARK: Helpers

    /// The first element of each id.
    private static func byID(_ items: [CanvasItem]) -> [UUID: CanvasItem] {
        Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Each value once, in first-seen order.
    private static func ordered<Value: Hashable>(_ values: [Value]) -> [Value] {
        var seen = Set<Value>()
        return values.filter { seen.insert($0).inserted }
    }

    /// The authors a doc names, by element id; a key that is not a uuid
    /// names nothing (the server reads them as uuids, in any case).
    private static func authors(_ doc: SharedPageDoc) -> [UUID: String] {
        Dictionary(doc.authors.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                   uniquingKeysWith: { first, _ in first })
    }
}
