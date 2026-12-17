import XCTest
@testable import MiraNoteKit

/// ios #340's fixture for the fake server's rules on pages made together:
/// "Lisbon" with Ann (owner), Sam, Kai and Lee (editors, joined in that
/// order) and Kim (viewer), each saving through route 13 as themselves.
@MainActor
class FakeTogetherCase: XCTestCase {
    let ann = "00000000-0000-4000-8000-0000000000a1"
    let sam = "00000000-0000-4000-8000-0000000000b2"
    let kai = "00000000-0000-4000-8000-0000000000c3"
    let lee = "00000000-0000-4000-8000-0000000000d4"
    let kim = "00000000-0000-4000-8000-0000000000e5"
    let lisbon = UUID()
    var api: FakeSharingAPI!

    override func setUp() async throws {
        api = FakeSharingAPI(me: ann)
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        api.serverCreate(lisbon, title: "Lisbon", owner: ann,
                         members: [ann: .owner, sam: .editor, kai: .editor, lee: .editor, kim: .viewer],
                         joined: [ann: day, sam: day + 60, kai: day + 120, lee: day + 180, kim: day + 240])
    }

    func text(_ words: String, top: CGFloat = 40) -> CanvasItem {
        CanvasItem(content: .text(TextBlock(text: words)), position: CGPoint(x: 150, y: top + 30),
                   size: CGSize(width: 240, height: 60))
    }

    /// A page document holding `items`, each by the author `authors` gives.
    func doc(_ items: [CanvasItem], authors: [String]) -> SharedPageDoc {
        SharedPageDoc(memory: Memory(title: "Sintra", items: items),
                      authors: Dictionary(uniqueKeysWithValues: zip(items.map(\.id.uuidString), authors)))
    }

    /// Route 13 as `user`, on their phone.
    @discardableResult
    func put(_ page: UUID, as user: String, base: Int, mode: SharedPageMode = .together,
             _ doc: SharedPageDoc, snapshot: UUID? = nil) async throws -> PageSaved {
        api.me = user
        return try await api.putPage(page, in: lisbon,
                                     save: PageSave(baseVersion: base, mode: mode, doc: doc, snapshotAssetID: snapshot))
    }

    /// The reason route 13 refuses this save with; nil when it is saved.
    func refusal(_ page: UUID, as user: String, base: Int, mode: SharedPageMode = .together,
                 _ doc: SharedPageDoc) async -> SharingReason? {
        do {
            try await put(page, as: user, base: base, mode: mode, doc)
            return nil
        } catch SharingError.refused(_, let reason, _) {
            return reason
        } catch {
            XCTFail("not a refusal: \(error)")
            return nil
        }
    }

    /// A page saved on the server: its id and elements.
    func stored(_ page: UUID) -> SharedPageChange? { api.serverPage(page, in: lisbon) }

    func storedIDs(_ page: UUID) -> [UUID] { stored(page)?.doc?.memory.items.map(\.id) ?? [] }

    func storedAuthors(_ page: UUID) -> [String: String] { stored(page)?.doc?.authors ?? [:] }

    /// A page made together, started by `creator`, with one element by
    /// each of `authors` (the creator's first): their ids in that order.
    func together(by creator: String, elements authors: [String], snapshot: UUID? = nil)
        async throws -> (page: UUID, items: [CanvasItem]) {
        let page = UUID()
        let mine = authors.filter { $0 == creator }.map { text("by \($0.suffix(2))") }
        try await put(page, as: creator, base: 0, doc(mine, authors: mine.map { _ in creator }))
        var items = mine
        var version = 1
        for author in authors where author != creator {
            let item = text("by \(author.suffix(2))", top: CGFloat(items.count) * 80 + 40)
            items.append(item)
            let before = storedAuthors(page)
            let owners = items.map { found in found.id == item.id ? author : before[found.id.uuidString] ?? "" }
            try await put(page, as: author, base: version, doc(items, authors: owners))
            version += 1
        }
        if let snapshot {
            api.serverSave(page: SharedPageChange(id: page, seq: 0, mode: .together, authorID: creator,
                                                  version: version, doc: stored(page)?.doc,
                                                  snapshotAssetID: snapshot), in: lisbon)
        }
        return (page, items)
    }
}
