import Foundation

/// What Home shows of the user's pages (Home K, #354): the latest memory
/// card and the picture on each collection tile.

/// The page the latest-memory card opens, with the collection it is in.
public struct LatestPage: Equatable, Sendable {
    public let collection: MemoryCollection
    public let memory: Memory

    public init(collection: MemoryCollection, memory: Memory) {
        self.collection = collection
        self.memory = memory
    }
}

extension MemoryCollection {
    /// The page the collection screen lists first: the newest by memory
    /// date, of pages on the same date the first in the collection (the
    /// screen's sort keeps their order). nil while the collection is empty.
    public var newestPage: Memory? {
        Self.newest(memories)
    }

    /// The newest page that is not blank, in the same order; nil when
    /// every page is blank.
    public var newestFilledPage: Memory? {
        Self.newest(memories.filter { !$0.isBlank })
    }

    /// The page a Home tile shows: the newest that is not blank, as the
    /// latest card picks, else the newest page; nil while empty.
    public var tilePage: Memory? {
        newestFilledPage ?? newestPage
    }

    /// `max(by:)` keeps the first of equal elements.
    private static func newest(_ pages: [Memory]) -> Memory? {
        pages.max { $0.memoryDate < $1.memoryDate }
    }
}

extension MemoryLibrary {
    /// The newest page of the user's own collections that is not blank:
    /// the library holds neither shared collections nor the bin's pages.
    /// Of pages on the same date, the earlier collection's, and in it the
    /// one its tile shows.
    public var latestPage: LatestPage? {
        var latest: LatestPage?
        for collection in collections {
            guard let page = collection.newestFilledPage else { continue }
            if let current = latest, page.memoryDate <= current.memory.memoryDate { continue }
            latest = LatestPage(collection: collection, memory: page)
        }
        return latest
    }
}

extension Memory {
    /// Nothing on the page, no title and no background photo of the
    /// user's: the latest card never features it (a draft with content is
    /// fine). A page color or paper alone is blank, as every new page has
    /// one.
    public var isBlank: Bool {
        items.isEmpty
            && backgroundFileName.isEmpty
            && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The photo a Home tile shows for this page: its largest placed photo,
    /// the higher one of two the same size; nil when it has none, and the
    /// tile draws the page instead.
    public var tilePhoto: ImageRef? {
        let photos: [(ref: ImageRef, item: CanvasItem)] = items.compactMap { item in
            guard case .image(let ref) = item.content, !ref.fileName.isEmpty else { return nil }
            return (ref, item)
        }
        func area(_ item: CanvasItem) -> CGFloat { item.size.width * item.size.height }
        return photos.min { lhs, rhs in
            let (left, right) = (area(lhs.item), area(rhs.item))
            return left != right ? left > right : lhs.item.position.y < rhs.item.position.y
        }?.ref
    }
}
