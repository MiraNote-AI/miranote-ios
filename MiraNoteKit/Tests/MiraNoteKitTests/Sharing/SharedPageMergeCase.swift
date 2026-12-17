import XCTest
@testable import MiraNoteKit

/// ios #340's merge fixture: Ann's page made together, with her words over
/// Sam's photo. "Mine" is this phone's edit, saved by `me`; "theirs" is a
/// save that reached the server first.
class SharedPageMergeCase: XCTestCase {
    let ann = "00000000-0000-4000-8000-0000000000a1"
    let sam = "00000000-0000-4000-8000-0000000000b2"
    let me = "00000000-0000-4000-8000-000000000001"
    let pageID = UUID()
    let day = Date(timeIntervalSince1970: 1_800_000_000)
    let words = CanvasItem(content: .text(TextBlock(text: "Lisbon in May", pointSize: 30)),
                           position: CGPoint(x: 180, y: 70), size: CGSize(width: 300, height: 60))
    let photo = CanvasItem(content: .image(ImageRef(displayName: "p", fileName: "\(UUID().uuidString).jpg")),
                           position: CGPoint(x: 180, y: 300), size: CGSize(width: 300, height: 300), zIndex: 1)

    /// The page both sides started from.
    var base: SharedPageDoc { page([words, photo]) }

    /// The page holding `items` and changed by `change`: Ann's words and
    /// Sam's photo keep their authors, any other element is `author`'s.
    func page(_ items: [CanvasItem], newBy author: String = "", _ change: (inout Memory) -> Void = { _ in })
        -> SharedPageDoc {
        var memory = Memory(id: pageID, title: "Lisbon in May", createdAt: day, memoryDate: day, items: items)
        change(&memory)
        let known = [words.id: ann, photo.id: sam]
        return SharedPageDoc(memory: memory, authors: Dictionary(uniqueKeysWithValues: memory.items.map {
            ($0.id.uuidString, known[$0.id] ?? author)
        }))
    }

    func merge(mine: SharedPageDoc, theirs: SharedPageDoc, base: SharedPageDoc? = nil) -> SharedPageMerge.Result {
        SharedPageMerge.merge(base: base ?? self.base, mine: mine, theirs: theirs, saver: me)
    }

    func text(_ words: String, down: CGFloat, layer: Int = 2, id: UUID = UUID()) -> CanvasItem {
        CanvasItem(id: id, content: .text(TextBlock(text: words)), position: CGPoint(x: 180, y: down),
                   size: CGSize(width: 240, height: 40), zIndex: layer)
    }

    func moved(_ item: CanvasItem, by distance: CGFloat) -> CanvasItem {
        var moved = item
        moved.position.y += distance
        return moved
    }

    func ids(_ result: SharedPageMerge.Result) -> [UUID] { result.doc.memory.items.map(\.id) }

    func item(_ result: SharedPageMerge.Result, _ id: UUID) -> CanvasItem? {
        result.doc.memory.items.first { $0.id == id }
    }

    func author(_ result: SharedPageMerge.Result, _ id: UUID) -> String? { result.doc.authors[id.uuidString] }
}
