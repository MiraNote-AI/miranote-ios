import XCTest
@testable import MiraNoteKit

/// ios #319 (IOS-4): what Home, the shared collection screen and the
/// reader show of a shared collection (design.md 1.5, 5.3): the "New"
/// dot, who added what, a page's upload state, the removal notice once,
/// and nothing by a blocked person.
final class SharedShelfTests: SharingSyncCase {
    let sam = "00000000-0000-4000-8000-0000000000b2"

    // MARK: New since the last look

    func testAPageIsNewUntilThisPhoneOpensIt() async throws {
        let engine = engine()
        let collection = await joined(engine, pages: ["Tram 28"])
        let page = try XCTUnwrap(engine.library.collection(collection)?.pages.first)
        XCTAssertTrue(page.isNew, "another member's page, never opened here")
        XCTAssertTrue(engine.library.collection(collection)?.hasNew(hiding: []) == true, "Home's dot")

        await engine.open(page.id, in: collection)
        XCTAssertFalse(try XCTUnwrap(engine.library.collection(collection)?.pages.first).isNew)
        XCTAssertFalse(engine.library.collection(collection)?.hasNew(hiding: []) == true)
    }

    func testAChangedPageIsNewAgain() async throws {
        let engine = engine()
        let collection = await joined(engine)
        let id = annSaves("Tram 28", in: collection)
        await engine.pull(.refresh)
        await engine.open(id, in: collection)
        annSaves("Tram 28, later", in: collection, id: id, version: 2)
        await engine.pull(.refresh)
        XCTAssertTrue(try XCTUnwrap(engine.library.collection(collection)?.pages.first).isNew)
    }

    // MARK: Who added what

    func testNamesAreTheMembersOwn() {
        let collection = SharedCollection(
            id: UUID(), title: "Lisbon", ownerID: ann, role: .editor,
            members: [SharedMember(userID: ann, displayName: "Ann Lee", role: .owner),
                      SharedMember(userID: me, displayName: nil, role: .editor)])
        XCTAssertEqual(collection.name(of: ann), "Ann Lee")
        XCTAssertNil(collection.name(of: me), "no name typed yet")
        XCTAssertNil(collection.name(of: sam), "not a member (any more)")
        XCTAssertEqual(SharedPeople.firstName("Ann Lee"), "Ann")
        XCTAssertEqual(SharedPeople.firstName("  Sam  "), "Sam")
        XCTAssertEqual(SharedPeople.initial("ann"), "A")
        let chinese = "\u{738B}\u{5C0F}\u{660E}"
        XCTAssertEqual(SharedPeople.firstName(chinese), chinese, "a name without spaces stays whole")
        XCTAssertEqual(SharedPeople.initial(chinese), "\u{738B}")
    }

    func testATogetherPagesAuthorsInTheOrderTheyAdded() {
        let first = item(), second = item(), third = item()
        let page = shared(mode: .together, author: ann, items: [first, second, third],
                          authors: [first.id: ann, second.id: sam, third.id: ann])
        XCTAssertEqual(page.authorIDs, [ann, sam])
        XCTAssertEqual(page.author(of: second.id), sam)

        let own = shared(author: sam, items: [item()])
        XCTAssertEqual(own.authorIDs, [sam], "an own page without `authors`: its author everywhere")
        XCTAssertEqual(own.author(of: own.doc.memory.items[0].id), sam)
    }

    func testElementAuthorsAreReadWhateverTheCaseOfTheirIDs() {
        let first = item()
        let page = SharedPage(id: UUID(), mode: .together, author: ann,
                              doc: SharedPageDoc(memory: Memory(items: [first]),
                                                 authors: [first.id.uuidString.lowercased(): sam]))
        XCTAssertEqual(page.author(of: first.id), sam, "the server may write ids in lowercase")
    }

    func testPageCountsPerMember() {
        let collection = SharedCollection(id: UUID(), title: "Lisbon", ownerID: ann, role: .editor,
                                          pages: [shared(author: ann), shared(author: ann), shared(author: sam)])
        XCTAssertEqual(collection.pageCount(of: ann), 2)
        XCTAssertEqual(collection.pageCount(of: sam), 1)
        XCTAssertEqual(collection.pageCount(of: me), 0)
    }

    // MARK: Blocked people (design.md 11)

    func testABlockedPersonsPagesAndElementsAreLeftOut() {
        let annsLine = item(), samsLine = item()
        var together = shared(mode: .together, author: ann, items: [annsLine, samsLine],
                              authors: [annsLine.id: ann, samsLine.id: sam])
        together.lastSeenVersion = together.version
        let samsPage = shared(author: sam)
        XCTAssertTrue(samsPage.isNew)
        let collection = SharedCollection(id: UUID(), title: "Lisbon", ownerID: ann, role: .editor,
                                          pages: [together, samsPage])

        XCTAssertEqual(collection.visiblePages(hiding: [sam]).map(\.id), [together.id], "their pages leave the grid")
        XCTAssertEqual(together.memory(hiding: [sam]).items.map(\.id), [annsLine.id],
                       "their elements are not drawn on a together page")
        XCTAssertEqual(together.memory(hiding: []).items.count, 2)
        XCTAssertEqual(collection.pageCount(of: sam, hiding: [sam]), 0)
        XCTAssertFalse(collection.hasNew(hiding: [sam]), "a hidden page puts no dot on Home")
        XCTAssertTrue(collection.hasNew(hiding: []))
    }

    // MARK: Upload states (design.md 5.3)

    func testAPageWaitingToUploadCountsItsFilesUp() {
        let photoA = "\(UUID().uuidString).jpg", photoB = "\(UUID().uuidString).jpg"
        let collectionID = UUID()
        var page = shared(author: me, files: [photoA, photoB])
        page.status = .pending
        var library = SharedLibrary(collections: [SharedCollection(id: collectionID, title: "Lisbon", ownerID: me,
                                                                   role: .owner, pages: [page])])
        library.outbox = [upload(photoB, page: page.id, in: collectionID),
                          OutboxOperation(collectionID: collectionID, kind: .putPage(pageID: page.id))]

        XCTAssertEqual(library.state(of: page, in: collectionID, online: true), .uploading(sent: 1, total: 2))
        XCTAssertEqual(library.state(of: page, in: collectionID, online: false), .waitingForNetwork)

        library.outbox[1].failure = SharingFailure(status: 429, reason: "quota_exceeded")
        XCTAssertEqual(library.state(of: page, in: collectionID, online: true), .failed(reason: "quota_exceeded"))

        library.outbox = []
        page.status = .synced
        XCTAssertEqual(library.state(of: page, in: collectionID, online: false), .synced)
    }

    func testAFailedPageSaysSoWithoutItsOperation() {
        var page = shared(author: me)
        page.status = .failed(reason: "too_large")
        let library = SharedLibrary()
        XCTAssertEqual(library.state(of: page, in: UUID(), online: true), .failed(reason: "too_large"))
    }

    // MARK: Removed or deleted: Home says so once

    func testARemovalIsShownOnceAndNamesWhoDeleted() async throws {
        let engine = engine()
        api.serverSetName("Ann Lee", for: ann)
        let collection = await joined(engine)
        api.serverRemoveMe(from: collection, why: .deleted)
        await engine.pull(.refresh)

        let notices = engine.takeRemovals()
        XCTAssertEqual(notices.map(\.title), ["Lisbon"])
        XCTAssertEqual(notices.first?.ownerName, "Ann Lee", "Ann deleted Lisbon")
        XCTAssertEqual(engine.takeRemovals(), [], "once")
        XCTAssertEqual(self.engine().library.removals, [], "and not again after a relaunch")
    }

    // MARK: Members

    func testMembersCarryTheDayTheyJoinedWhenTheServerSendsIt() throws {
        let body = """
        {"id": "\(UUID().uuidString.lowercased())", "title": "Lisbon", "owner_id": "\(ann)", "role": "editor",
         "seq": 3, "members": [
           {"user_id": "\(ann)", "display_name": "Ann", "role": "owner", "joined_at": "2026-12-09T10:00:00Z"},
           {"user_id": "\(me)", "display_name": null, "role": "editor"}]}
        """
        let synced = try SharingJSON.decoder.decode(SyncCollection.self, from: Data(body.utf8))
        XCTAssertEqual(synced.members?.first?.joinedAt, Date(timeIntervalSince1970: 1_796_810_400))
        XCTAssertNil(synced.members?.last?.joinedAt)

        let kept = try JSONDecoder().decode(SharedMember.self,
                                            from: JSONEncoder().encode(try XCTUnwrap(synced.members?.first)))
        XCTAssertEqual(kept.joinedAt, synced.members?.first?.joinedAt, "kept in shared.json too")
    }

    func testTheFakeServerSendsJoinDates() async throws {
        let engine = engine()
        let collection = UUID()
        let day = Date(timeIntervalSince1970: 1_796_810_400)
        api.serverCreate(collection, title: "Lisbon", owner: ann, members: [ann: .owner, me: .editor],
                         joined: [ann: day])
        await engine.pull(.joined)
        let members = try XCTUnwrap(engine.library.collection(collection)?.members)
        XCTAssertEqual(members.first { $0.userID == ann }?.joinedAt, day)
    }

    // MARK: Helpers

    private func item() -> CanvasItem {
        CanvasItem(content: .text(TextBlock(text: "line")), position: .zero)
    }

    private func shared(mode: SharedPageMode = .own, author: String, items: [CanvasItem] = [],
                        authors: [UUID: String] = [:], files: [String] = []) -> SharedPage {
        var memory = Memory(title: "page", items: items)
        memory.items += files.map {
            CanvasItem(content: .image(ImageRef(displayName: "p", fileName: $0)), position: .zero)
        }
        let byID = Dictionary(uniqueKeysWithValues: authors.map { ($0.key.uuidString, $0.value) })
        let doc = SharedPageDoc(memory: memory, authors: byID)
        return SharedPage(id: UUID(), mode: mode, author: author, version: 1, doc: doc)
    }

    private func upload(_ fileName: String, page: UUID, in collection: UUID) -> OutboxOperation {
        OutboxOperation(collectionID: collection, kind: .uploadAsset(SharedAssetUpload(
            assetID: UUID(uuidString: String(fileName.prefix(36)))!, pageID: page, kind: .photo,
            contentType: "image/jpeg", fileName: fileName)))
    }
}
