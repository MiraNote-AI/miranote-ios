import XCTest
@testable import MiraNoteKit

/// ios #316 part 4: every write goes through a persisted outbox, in order
/// per collection with a page's files before the page (since ios #344,
/// one page's waiting upload holds back only that page:
/// `SharingOutboxPerPageTests`); network errors and 5xx back off from 2 s
/// to 5 min, other 4xx stop with their reason.
@MainActor
final class SharingOutboxTests: XCTestCase {
    var folder: URL!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var signedIn: String? = "00000000-0000-4000-8000-000000000001"
    var api: FakeSharingAPI!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)/Shared")
        api = FakeSharingAPI()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    func engine() -> SharingEngine {
        SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { [unowned self] in signedIn },
                      now: { [unowned self] in clock }, runsOnItsOwn: false)
    }

    /// A page with one photo, its file already in `Shared/media`.
    func page(in engine: SharingEngine, title: String = "Tram 28") throws -> (SharedPage, SharedAssetUpload) {
        let asset = UUID()
        let fileName = "\(asset.uuidString).jpg"
        try engine.store.saveMedia(Data(title.utf8), fileName: fileName)
        let item = CanvasItem(content: .image(ImageRef(displayName: "photo", fileName: fileName)), position: .zero)
        let pageID = UUID()
        let doc = SharedPageDoc(memory: Memory(title: title, items: [item]), authors: [item.id.uuidString: signedIn!])
        let upload = SharedAssetUpload(assetID: asset, pageID: pageID, kind: .photo, contentType: "image/jpeg",
                                       fileName: fileName)
        return (SharedPage(id: pageID, author: signedIn!, doc: doc), upload)
    }

    func testFilesGoBeforeThePageAndFIFOWithinTheCollection() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let (first, photo) = try page(in: engine)
        let (second, other) = try page(in: engine, title: "Pasteis")
        engine.savePage(first, newFiles: [photo], in: collection)
        engine.savePage(second, newFiles: [other], in: collection)
        XCTAssertEqual(engine.library.outbox.count, 5)
        XCTAssertEqual(engine.library.collection(collection)?.pages.map(\.status), [.pending, .pending])

        await engine.drain()

        XCTAssertEqual(api.calls, ["PUT collection",
                                   "POST asset", "PUT storage", "PUT page",
                                   "POST asset", "PUT storage", "PUT page"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(api.serverPage(first.id, in: collection)?.version, 1)
        XCTAssertEqual(api.assets[photo.assetID], Data("Tram 28".utf8))
        let pages = try XCTUnwrap(engine.library.collection(collection)?.pages)
        XCTAssertEqual(pages.map(\.status), [.synced, .synced])
        XCTAssertEqual(pages.map(\.version), [1, 1])
    }

    func testASecondSaveOfAWaitingPageIsNotQueuedTwice() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        var (page, photo) = try page(in: engine)
        engine.savePage(page, newFiles: [photo], in: collection)
        page.doc.memory.title = "Tram 28, again"
        engine.savePage(page, in: collection)
        XCTAssertEqual(engine.library.outbox.filter { $0.kind == .putPage(pageID: page.id) }.count, 1)

        await engine.drain()
        XCTAssertEqual(api.serverPage(page.id, in: collection)?.doc?.memory.title, "Tram 28, again",
                       "the page goes as it is when it is sent")
    }

    func testNetworkErrorsAnd5xxBackOffFrom2SecondsTo5Minutes() async throws {
        XCTAssertEqual((1...10).map { SharingEngine.backoff(attempts: $0) },
                       [2, 4, 8, 16, 32, 64, 128, 256, 300, 300])
        let engine = engine()
        api.failures["PUT collection"] = [.network(.offline), .unavailable(status: 503), .network(.timedOut)]
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))

        await engine.drain()
        XCTAssertEqual(engine.library.outbox.first?.attempts, 1)
        XCTAssertEqual(engine.library.outbox.first?.notBefore, clock.addingTimeInterval(2))

        await engine.drain()
        XCTAssertEqual(api.calls.count, 1, "not before its time")

        clock.addTimeInterval(2)
        await engine.drain()
        XCTAssertEqual(engine.library.outbox.first?.notBefore, clock.addingTimeInterval(4))
        clock.addTimeInterval(4)
        await engine.drain()
        XCTAssertEqual(engine.library.outbox.first?.attempts, 3)
        clock.addTimeInterval(8)
        await engine.drain()

        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertTrue(api.serverHasCollection(collection))
        XCTAssertEqual(api.calls.count, 4)
    }

    func testOther4xxStopWithTheReasonKeptAndHoldOnlyThatPage() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let (big, bigPhoto) = try page(in: engine)
        let (small, _) = try page(in: engine, title: "Small")
        engine.savePage(big, newFiles: [bigPhoto], in: collection)
        engine.savePage(big, in: collection)
        engine.savePage(SharedPage(id: small.id, author: small.author,
                                   doc: SharedPageDoc(memory: Memory(title: "Words only"))), in: collection)
        api.failures["POST asset"] = [.refused(status: 413, reason: .tooLarge, detail: "too big")]

        await engine.drain()

        let stopped = try XCTUnwrap(engine.library.outbox.first { $0.failure != nil })
        XCTAssertEqual(stopped.failure, SharingFailure(status: 413, reason: "too_large", detail: "too big"))
        XCTAssertEqual(engine.library.outbox.count, 2, "the stopped file and its page wait")
        XCTAssertNil(api.serverPage(big.id, in: collection), "its page is held back")
        XCTAssertEqual(api.serverPage(small.id, in: collection)?.version, 1, "another page still goes")
        let pages = try XCTUnwrap(engine.library.collection(collection)?.pages)
        XCTAssertEqual(pages.first { $0.id == big.id }?.status, .failed(reason: "too_large"))

        await engine.drain()
        XCTAssertEqual(api.calls.filter { $0 == "POST asset" }.count, 1, "a stopped item is not retried by itself")

        engine.retry(stopped.id)
        await engine.drain()
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(api.serverPage(big.id, in: collection)?.version, 1)
        XCTAssertEqual(engine.library.collection(collection)?.pages.first { $0.id == big.id }?.status, .synced)
    }

    func testAStoppedCollectionHoldsItsWholeQueueButNotOthers() async throws {
        let engine = engine()
        api.failures["PUT collection"] = [.refused(status: 409, reason: .collectionLimit, detail: nil)]
        let full = try XCTUnwrap(engine.createCollection(title: "One too many"))
        engine.enqueue(.renameCollection(title: "Renamed"), in: full)
        let other = try XCTUnwrap(engine.createCollection(title: "Lisbon"))

        await engine.drain()

        XCTAssertEqual(engine.library.outbox.map(\.collectionID), [full, full])
        XCTAssertEqual(engine.library.outbox.first?.failure?.reason, "collection_limit")
        XCTAssertTrue(api.serverHasCollection(other))
    }

    func testOneCollectionBackingOffDoesNotHoldAnother() async throws {
        let engine = engine()
        api.failures["PUT collection"] = [.unavailable(status: 502)]
        let slow = try XCTUnwrap(engine.createCollection(title: "Slow"))
        engine.enqueue(.renameCollection(title: "Slow, renamed"), in: slow)
        let other = try XCTUnwrap(engine.createCollection(title: "Lisbon"))

        await engine.drain()

        XCTAssertTrue(api.serverHasCollection(other))
        XCTAssertFalse(api.serverHasCollection(slow))
        XCTAssertEqual(api.calls, ["PUT collection", "PUT collection"], "the rename waits behind its collection")
    }

    func testTheOutboxSurvivesARelaunch() async throws {
        api.failures["PUT collection"] = [.network(.unreachable)]
        let first = engine()
        let collection = try XCTUnwrap(first.createCollection(title: "Lisbon"))
        await first.drain()
        XCTAssertEqual(first.library.outbox.count, 1)

        let relaunched = engine()
        XCTAssertEqual(relaunched.library, first.library)
        XCTAssertEqual(relaunched.library.outbox.first?.attempts, 1)
        clock.addTimeInterval(2)
        await relaunched.drain()

        XCTAssertTrue(relaunched.library.outbox.isEmpty)
        XCTAssertTrue(api.serverHasCollection(collection))
        XCTAssertEqual(engine().library.outbox, [], "written through")
    }

    func testSignedOutSendsNothingAndAnEndedSignInPauses() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        signedIn = nil
        await engine.drain()
        XCTAssertEqual(api.calls, [])

        signedIn = "00000000-0000-4000-8000-000000000001"
        api.failures["PUT collection"] = [.signedOut]
        await engine.drain()
        XCTAssertEqual(engine.library.outbox.first?.attempts, 0, "an ended sign-in is no failed try")
        XCTAssertNil(engine.library.outbox.first?.failure)
        await engine.drain()
        XCTAssertTrue(api.serverHasCollection(collection))
    }

    func testAnOwnPageConflictTakesTheServersVersionAndTriesAgain() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let (page, _) = try page(in: engine)
        engine.savePage(SharedPage(id: page.id, author: page.author, doc: SharedPageDoc(memory: Memory(title: "A"))),
                        in: collection)
        await engine.drain()
        // The author saved it on another phone too.
        api.serverSave(page: SharedPageChange(id: page.id, seq: 0, mode: .own, authorID: page.author, version: 2,
                                              doc: SharedPageDoc(memory: Memory(title: "B"))), in: collection)
        var edited = try XCTUnwrap(engine.library.collection(collection)?.pages.first)
        edited.doc.memory.title = "C"
        engine.savePage(edited, in: collection)

        await engine.drain()
        XCTAssertEqual(engine.library.collection(collection)?.pages.first?.version, 2)
        clock.addTimeInterval(2)
        await engine.drain()

        XCTAssertEqual(api.serverPage(page.id, in: collection)?.version, 3)
        XCTAssertEqual(api.serverPage(page.id, in: collection)?.doc?.memory.title, "C", "the newest save wins")
    }

    /// api #174: a 429 is `rate_limited` with `Retry-After`.
    func testARateLimitWaitsForRetryAfterThenTheBackoffAgain() async throws {
        let engine = engine()
        _ = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        api.failures["PUT collection"] = [.rateLimited(retryAfter: 40), .rateLimited(retryAfter: nil)]
        await engine.drain()
        XCTAssertEqual(engine.library.outbox.first?.notBefore, clock.addingTimeInterval(40))
        clock.addTimeInterval(40)
        await engine.drain()
        XCTAssertEqual(engine.library.outbox.first?.notBefore, clock.addingTimeInterval(4), "no header: the backoff")
        XCTAssertNil(engine.library.outbox.first?.failure)
    }

    /// api #174: `not_member` on a collection route means no longer in it.
    func testNotAMemberDropsTheCollectionAndItsWaitingWrites() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        await engine.drain()
        engine.enqueue(.renameCollection(title: "Porto"), in: collection)
        engine.savePage(SharedPage(id: UUID(), author: signedIn!, doc: SharedPageDoc(memory: Memory(title: "x"))),
                        in: collection)
        api.failures["PUT collection"] = [.refused(status: 403, reason: .notMember, detail: nil)]
        await engine.drain()
        XCTAssertNil(engine.library.collection(collection))
        XCTAssertEqual(engine.library.outbox, [])
        XCTAssertEqual(engine.library.removals.map(\.why), [.removed])
        XCTAssertEqual(api.calls.filter { $0 == "PUT page" }, [], "nothing more was sent for it")
    }

    /// Given up, a page takes the server's copy back: the sync passed it by
    /// while the save waited.
    func testDiscardingAStoppedSaveBringsBackTheServersPage() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let saved = SharedPage(id: UUID(), author: signedIn!, doc: SharedPageDoc(memory: Memory(title: "on server")))
        engine.savePage(saved, in: collection)
        await engine.drain()
        var edited = try XCTUnwrap(engine.library.collection(collection)?.pages.first)
        edited.doc.memory.title = "too large"
        engine.savePage(edited, in: collection)
        api.failures["PUT page"] = [.refused(status: 413, reason: .docTooLarge, detail: nil)]
        await engine.drain()
        let stopped = try XCTUnwrap(engine.library.outbox.first)

        await engine.discard(stopped.id)
        let page = try XCTUnwrap(engine.library.collection(collection)?.pages.first)
        XCTAssertEqual(page.doc.memory.title, "on server")
        XCTAssertEqual(page.status, .synced)
        XCTAssertEqual(engine.library.outbox, [])

        // Never on the server: the page goes.
        let unsent = SharedPage(id: UUID(), author: signedIn!, doc: SharedPageDoc(memory: Memory(title: "new")))
        api.failures["PUT page"] = [.refused(status: 422, reason: .invalidDoc, detail: nil)]
        engine.savePage(unsent, in: collection)
        await engine.drain()
        await engine.discard(try XCTUnwrap(engine.library.outbox.first).id)
        XCTAssertEqual(engine.library.collection(collection)?.pages.map(\.id), [saved.id])
    }

    func testDeletingWhatIsAlreadyGoneIsDone() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        engine.enqueue(.deletePage(pageID: UUID()), in: collection)
        await engine.drain()
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }
}
