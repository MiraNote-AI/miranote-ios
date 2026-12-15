import XCTest
@testable import MiraNoteKit

/// ios #321 (IOS-7): deleting a page for everyone (its author, or the
/// owner any page), the origins that go with a page or a collection, and
/// a refused page's Try again and Remove.
final class SharedPageDeleteTests: SharedMembersCase {
    // MARK: Pages

    func testWhoMayDeleteAPageForEveryone() async throws {
        let engine = engine()
        let collection = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        let mine = save("Tram", by: me, in: collection)
        let annsPage = save("Belem", by: ann, in: collection)
        await engine.pull(.refresh)
        let journal = origin(engine, page: mine, in: collection)

        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.deletePage(annsPage, in: collection) }),
                       .forbiddenRole, "an editor deletes only their own")
        try engine.deletePage(mine, in: collection)

        XCTAssertEqual(titles(engine, collection), ["Belem"])
        XCTAssertNil(engine.library.origins[journal], "the origin that named it goes")
        XCTAssertEqual(kinds(engine), [.deletePage(pageID: mine)])
        await engine.drain()
        XCTAssertNil(api.serverPage(mine, in: collection))

        api.serverSetRole(.viewer, of: me, in: collection)
        let old = save("Alfama", by: me, in: collection)
        await engine.pull(.refresh)
        let viewer = try XCTUnwrap(engine.library.collection(collection))
        XCTAssertFalse(engine.canDelete(try XCTUnwrap(viewer.pages.first { $0.id == old }), in: viewer),
                       "a viewer no longer deletes even their own (route 15)")
    }

    func testTheOwnerDeletesAnotherPersonsPage() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor])
        let annsPage = save("Belem", by: ann, in: collection)
        await engine.pull(.refresh)

        try engine.deletePage(annsPage, in: collection)

        XCTAssertEqual(titles(engine, collection), [])
        await engine.drain()
        XCTAssertNil(api.serverPage(annsPage, in: collection), "the server allows the owner's delete")
        XCTAssertTrue(engine.library.outbox.isEmpty, "nothing stopped")
        await engine.pull(.refresh)
        XCTAssertEqual(titles(engine, collection), [])
    }

    func testBeingRemovedOrTheCollectionDeletedDropsItsOrigins() async throws {
        let engine = engine()
        let removed = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        let deleted = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        let kept = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        let pages = [removed, deleted, kept].map { save("Mine", by: me, in: $0) }
        await engine.pull(.refresh)
        let journals = zip(pages, [removed, deleted, kept]).map { origin(engine, page: $0, in: $1) }

        api.serverRemoveMe(from: removed, why: .removed)
        api.serverRemoveMe(from: deleted, why: .deleted)
        await engine.pull(.refresh)

        XCTAssertNil(engine.library.origins[journals[0]])
        XCTAssertNil(engine.library.origins[journals[1]])
        XCTAssertNotNil(engine.library.origins[journals[2]])
        XCTAssertEqual(Set(engine.library.removals.map(\.why)), [.removed, .deleted], "Home tells of both")
    }

    // MARK: A refused page: Try again, Remove

    func refusedPage(_ engine: SharingEngine, in collection: UUID) async throws -> UUID {
        let asset = UUID()
        let fileName = "\(asset.uuidString).jpg"
        try engine.store.saveMedia(Data("Alfama".utf8), fileName: fileName)
        let item = CanvasItem(content: .image(ImageRef(displayName: "p", fileName: fileName)), position: .zero)
        let id = UUID()
        let doc = SharedPageDoc(memory: Memory(title: "Alfama", items: [item]), authors: [item.id.uuidString: me])
        api.failures["POST asset"] = [.refused(status: 429, reason: .quotaExceeded(used: 1, limit: 1), detail: nil)]
        engine.savePage(SharedPage(id: id, author: me, doc: doc),
                        newFiles: [SharedAssetUpload(assetID: asset, pageID: id, kind: .photo,
                                                     contentType: "image/jpeg", fileName: fileName)],
                        in: collection)
        await engine.drain()
        let page = try XCTUnwrap(engine.library.collection(collection)?.pages.first { $0.id == id })
        XCTAssertEqual(engine.library.state(of: page, in: collection, online: true), .failed(reason: "quota_exceeded"))
        return id
    }

    func testTryAgainSendsARefusedPageFromTheStart() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner])
        let id = try await refusedPage(engine, in: collection)

        engine.retryPage(id, in: collection)

        let waiting = try XCTUnwrap(engine.library.collection(collection)?.pages.first { $0.id == id })
        XCTAssertEqual(engine.library.state(of: waiting, in: collection, online: true), .uploading(sent: 0, total: 1))
        await engine.drain()
        XCTAssertEqual(api.serverPage(id, in: collection)?.version, 1)
        XCTAssertEqual(engine.library.collection(collection)?.pages.first { $0.id == id }?.status, .synced)
    }

    func testRemoveTakesARefusedPageOutWithNothingSent() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner])
        let id = try await refusedPage(engine, in: collection)
        let calls = api.calls.count

        try engine.deletePage(id, in: collection)

        XCTAssertEqual(titles(engine, collection), [])
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(files(engine), [])
        await engine.drain()
        XCTAssertEqual(api.calls.count, calls, "the server never had it")
    }
}
