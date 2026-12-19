import XCTest
@testable import MiraNoteKit

/// ios #344 (design.md 5.2): the outbox keeps a page's files before the
/// page, and an operation about the collection keeps its place, but one
/// page's upload backing off does not hold back another page's save in
/// the same collection. One operation is out at a time.
@MainActor
final class SharingOutboxPerPageTests: XCTestCase {
    let me = "00000000-0000-4000-8000-000000000001"
    var folder: URL!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var api: FakeSharingAPI!
    var engine: SharingEngine!
    var lisbon: UUID!

    /// Lisbon, made here and on the server.
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("per-page-\(UUID().uuidString)/Shared")
        api = FakeSharingAPI(me: me)
        engine = SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { [unowned self] in me },
                               now: { [unowned self] in clock }, runsOnItsOwn: false)
        lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        await engine.drain()
        XCTAssertEqual(api.calls, ["PUT collection"])
    }

    override func tearDown() async throws {
        engine = nil
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    /// The writer's page with a photo, its file already in `Shared/media`.
    func pageWithPhoto(_ title: String) throws -> (SharedPage, SharedAssetUpload) {
        let asset = UUID()
        let fileName = "\(asset.uuidString).jpg"
        try engine.store.saveMedia(Data(title.utf8), fileName: fileName)
        let item = CanvasItem(content: .image(ImageRef(displayName: "photo", fileName: fileName)), position: .zero)
        let pageID = UUID()
        let doc = SharedPageDoc(memory: Memory(title: title, items: [item]), authors: [item.id.uuidString: me])
        let upload = SharedAssetUpload(assetID: asset, pageID: pageID, kind: .photo, contentType: "image/jpeg",
                                       fileName: fileName)
        return (SharedPage(id: pageID, author: me, doc: doc), upload)
    }

    /// The writer's page with words only: its save is its one operation.
    func wordsOnly(_ title: String) -> SharedPage {
        SharedPage(id: UUID(), author: me, doc: SharedPageDoc(memory: Memory(title: title)))
    }

    func stored(_ page: SharedPage) -> SharedPage? {
        engine.library.collection(lisbon)?.pages.first { $0.id == page.id }
    }

    /// The clock moves on, and whatever is due goes.
    func after(_ seconds: TimeInterval) async {
        clock.addTimeInterval(seconds)
        await engine.drain()
    }

    func count(_ route: String) -> Int { api.calls.filter { $0 == route }.count }

    // MARK: The new rule

    func testAnotherPagesSaveGoesWhileOnePagesUploadBacksOff() async throws {
        let (alfama, photo) = try pageWithPhoto("Alfama")
        var sintra = wordsOnly("Sintra")
        api.failures["POST asset"] = Array(repeating: .unavailable(status: 503), count: 20)
        engine.savePage(alfama, newFiles: [photo], in: lisbon)
        engine.savePage(sintra, in: lisbon)

        await engine.drain()

        XCTAssertEqual(api.serverPage(sintra.id, in: lisbon)?.version, 1, "Sintra's save went")
        XCTAssertEqual(stored(sintra)?.status, .synced)
        XCTAssertNil(api.serverPage(alfama.id, in: lisbon), "Alfama waits for its photo")
        XCTAssertEqual(stored(alfama)?.status, .pending)
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.uploadAsset(photo), .putPage(pageID: alfama.id)])
        XCTAssertEqual(engine.library.outbox.first?.attempts, 1)

        // Edited again while the photo still fails: it goes again, at once.
        sintra.doc.memory.title = "Sintra in the fog"
        engine.savePage(sintra, in: lisbon)
        await engine.drain()
        XCTAssertEqual(api.serverPage(sintra.id, in: lisbon)?.doc?.memory.title, "Sintra in the fog")
        XCTAssertEqual(count("POST asset"), 1, "the photo waits for its backoff")
        await after(2)
        XCTAssertEqual(count("POST asset"), 2)
        XCTAssertEqual(engine.library.outbox.first?.attempts, 2)
        XCTAssertNil(api.serverPage(alfama.id, in: lisbon))
    }

    // MARK: What stays

    func testAPagesOwnSaveStillWaitsForItsUpload() async throws {
        let (alfama, photo) = try pageWithPhoto("Alfama")
        api.failures["POST asset"] = Array(repeating: .unavailable(status: 503), count: 3)
        engine.savePage(alfama, newFiles: [photo], in: lisbon)

        await engine.drain()
        await after(2)
        await after(4)

        XCTAssertEqual(count("POST asset"), 3)
        XCTAssertEqual(count("PUT page"), 0, "the page never goes before its photo")
        XCTAssertNil(api.serverPage(alfama.id, in: lisbon))
        await after(8)
        XCTAssertEqual(Array(api.calls.suffix(3)), ["POST asset", "PUT storage", "PUT page"])
        XCTAssertEqual(api.serverPage(alfama.id, in: lisbon)?.version, 1)
        XCTAssertEqual(api.assets[photo.assetID], Data("Alfama".utf8))
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testARenameQueuedAfterAFailingUploadStillWaits() async throws {
        let (alfama, photo) = try pageWithPhoto("Alfama")
        let sintra = wordsOnly("Sintra")
        api.failures["POST asset"] = [.unavailable(status: 503), .unavailable(status: 503)]
        engine.savePage(alfama, newFiles: [photo], in: lisbon)
        engine.enqueue(.renameCollection(title: "Lisboa"), in: lisbon)
        engine.savePage(sintra, in: lisbon)

        await engine.drain()
        await after(2)

        XCTAssertEqual(count("PUT collection"), 1, "only the create: the rename waits for the photo before it")
        XCTAssertEqual(count("PUT page"), 0, "a save queued after the rename waits for it")
        XCTAssertEqual(engine.library.outbox.count, 4)
        await after(4)
        XCTAssertEqual(Array(api.calls.suffix(5)),
                       ["POST asset", "PUT storage", "PUT page", "PUT collection", "PUT page"])
        XCTAssertEqual(api.serverPage(sintra.id, in: lisbon)?.version, 1)
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testACollectionWideOperationQueuedBeforeAPageSaveStillGoesFirst() async throws {
        api.failures["PUT collection"] = [.unavailable(status: 503)]
        engine.enqueue(.renameCollection(title: "Lisboa"), in: lisbon)
        let sintra = wordsOnly("Sintra")
        engine.savePage(sintra, in: lisbon)

        await engine.drain()

        XCTAssertEqual(count("PUT page"), 0, "the save waits for the rename before it")
        XCTAssertEqual(stored(sintra)?.status, .pending)
        await after(2)
        XCTAssertEqual(Array(api.calls.suffix(2)), ["PUT collection", "PUT page"])
        XCTAssertEqual(api.serverPage(sintra.id, in: lisbon)?.version, 1)

        // A collection made here: its pages wait for its create.
        api.failures["PUT collection"] = [.network(.offline)]
        let porto = try XCTUnwrap(engine.createCollection(title: "Porto"))
        let tiles = wordsOnly("Tiles")
        engine.savePage(tiles, in: porto)
        await engine.drain()
        XCTAssertEqual(count("PUT page"), 1, "Tiles waits for Porto")
        await after(2)
        XCTAssertEqual(Array(api.calls.suffix(2)), ["PUT collection", "PUT page"])
        XCTAssertEqual(api.serverPage(tiles.id, in: porto)?.version, 1)
    }

    func testOneOperationIsOutAtATime() async throws {
        let (alfama, photo) = try pageWithPhoto("Alfama")
        engine.savePage(alfama, newFiles: [photo], in: lisbon)
        engine.savePage(wordsOnly("Sintra"), in: lisbon)
        var held: CheckedContinuation<Void, Never>?
        api.gate = { route in
            guard route == "POST asset" else { return }
            await withCheckedContinuation { held = $0 }
        }

        async let drained: Void = engine.drain()
        await eventually { held != nil }
        await engine.drain()
        XCTAssertEqual(api.calls, ["PUT collection", "POST asset"], "nothing else goes while the photo is out")
        api.gate = nil
        held?.resume()
        await drained

        XCTAssertEqual(Array(api.calls.dropFirst()), ["POST asset", "PUT storage", "PUT page", "PUT page"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }
}
