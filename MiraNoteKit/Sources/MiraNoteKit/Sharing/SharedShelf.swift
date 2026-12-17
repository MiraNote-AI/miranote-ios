import Foundation

// What Home, the shared collection screen and the reader show of a shared
// collection (ios #319, design.md 1.5 and 5.3): what is new, who added
// what, how a page's upload stands, and nothing by a blocked person.

/// Names as members typed them (no email, no Apple ID: design.md 10.1).
public enum SharedPeople {
    /// The first word of a name: "Ann" of "Ann Lee". A name written
    /// without spaces (most Chinese names) stays whole.
    public static func firstName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? trimmed
    }

    /// The card's initial: the name's first letter, capitalized.
    public static func initial(_ name: String) -> String {
        firstName(name).first.map { String($0).uppercased() } ?? ""
    }
}

public extension SharedPage {
    /// Added or changed since this phone last opened it (the "New" dot).
    var isNew: Bool { version > lastSeenVersion }

    /// Who added an element: its entry in `doc.authors`, else the page's
    /// author (an own page has one author everywhere). Ids are matched
    /// whatever their case.
    func author(of itemID: CanvasItem.ID) -> String {
        doc.authors[itemID.uuidString]
            ?? doc.authors.first { UUID(uuidString: $0.key) == itemID }?.value
            ?? author
    }

    /// Everyone who added to the page, in the order of their first element;
    /// the page's author when it has no elements.
    var authorIDs: [String] {
        var seen: [String] = []
        for item in doc.memory.items {
            let id = author(of: item.id)
            if !seen.contains(id) { seen.append(id) }
        }
        return seen.isEmpty ? [author] : seen
    }

    /// The page as drawn for this reader: elements by a blocked person
    /// left out (design.md 11; the server still sends them, because a
    /// merge must keep them).
    func memory(hiding blocked: Set<String>) -> Memory {
        var memory = doc.memory
        guard !blocked.isEmpty else { return memory }
        memory.items.removeAll { blocked.contains(author(of: $0.id)) }
        return memory
    }
}

public extension SharedCollection {
    /// A member's name as typed; nil without one, or for someone no
    /// longer in the collection.
    func name(of userID: String) -> String? {
        guard let name = members.first(where: { $0.userID == userID })?.displayName?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    /// The grid's pages: a blocked person's own pages are left out.
    func visiblePages(hiding blocked: Set<String>) -> [SharedPage] {
        pages.filter { !blocked.contains($0.author) }
    }

    /// Home's "New" dot: a page shown in the grid changed since it was
    /// last opened here.
    func hasNew(hiding blocked: Set<String>) -> Bool {
        visiblePages(hiding: blocked).contains(where: \.isNew)
    }

    /// The pages a member added, for the members list.
    func pageCount(of userID: String, hiding blocked: Set<String> = []) -> Int {
        visiblePages(hiding: blocked).filter { $0.author == userID }.count
    }

    /// A member's own pages: what leaving or removal takes whole
    /// (design.md 1.7). A page made together is counted apart.
    func ownPageCount(of userID: String) -> Int {
        pages.filter { $0.mode == .own && $0.author == userID }.count
    }

    /// The pages made together a member added to: leaving or removal takes
    /// their elements off each (design.md 1.7, api #177's purge).
    func togetherPageCount(of userID: String) -> Int {
        pages.filter { page in
            page.mode == .together && page.doc.memory.items.contains { page.author(of: $0.id) == userID }
        }.count
    }
}

/// A page's card status (design.md 5.3).
public enum SharedPageState: Equatable, Sendable {
    /// What the server has.
    case synced
    /// Saved here and going up: `sent` of the page's `total` files are on
    /// the server.
    case uploading(sent: Int, total: Int)
    /// Saved here; the phone is offline.
    case waitingForNetwork
    /// A page made together whose save met a newer one after three merges
    /// (ios #340): it waits and tries again.
    case notSavedYet
    /// The server refused it: the reason code.
    case failed(reason: String)
}

public extension SharedLibrary {
    /// Where `page` stands: refused, waiting for the network, or how many
    /// of its files are up while its save waits in the outbox.
    func state(of page: SharedPage, in collectionID: UUID, online: Bool) -> SharedPageState {
        let waiting = outbox.filter { $0.collectionID == collectionID && $0.pageID == page.id }
        if let failure = waiting.compactMap(\.failure).first { return .failed(reason: failure.reason) }
        if case .failed(let reason) = page.status { return .failed(reason: reason) }
        guard !waiting.isEmpty || page.status == .pending else { return .synced }
        if waiting.contains(where: { $0.conflicted == true }) { return .notSavedYet }
        guard online else { return .waitingForNetwork }
        let unsent = Set(waiting.compactMap { operation -> String? in
            if case .uploadAsset(let upload) = operation.kind { return upload.fileName }
            return nil
        })
        let files = Set(page.doc.fileNames + [page.snapshotFileName].compactMap { $0 }).union(unsent)
        return .uploading(sent: files.count - unsent.count, total: files.count)
    }
}

extension SharingEngine {
    /// Collections this account is no longer in, for Home's notice: given
    /// once, then forgotten (design.md 5.3).
    public func takeRemovals() -> [SharedRemoval] {
        let removals = library.removals
        guard !removals.isEmpty else { return [] }
        update { $0.removals = [] }
        return removals
    }
}
