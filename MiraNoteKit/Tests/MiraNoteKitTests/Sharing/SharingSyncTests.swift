import XCTest
@testable import MiraNoteKit

/// The sync tests' fixture: an engine on a fake server where Ann owns
/// collections the caller joins.
@MainActor
class SharingSyncCase: XCTestCase {
    var folder: URL!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    let me = "00000000-0000-4000-8000-000000000001"
    let ann = "00000000-0000-4000-8000-0000000000a1"
    var unmetered = false
    var api: FakeSharingAPI!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)/Shared")
        api = FakeSharingAPI(me: me)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    func engine(runsOnItsOwn: Bool = false,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in }) -> SharingEngine {
        SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { [unowned self] in me },
                      now: { [unowned self] in clock }, sleep: sleep, unmetered: { [unowned self] in unmetered },
                      runsOnItsOwn: runsOnItsOwn)
    }

    /// Ann's page on the server: `files` stored there, named in its doc.
    @discardableResult
    func annSaves(_ title: String, in collection: UUID, id: UUID = UUID(), version: Int = 1,
                  photo: UUID? = nil, snapshot: UUID? = nil) -> UUID {
        var memory = Memory(title: title)
        if let photo {
            memory.items = [CanvasItem(content: .image(ImageRef(displayName: "p", fileName: "\(photo.uuidString).jpg")),
                                       position: .zero)]
            api.serverStore(asset: photo, data: Data("photo \(title)".utf8))
        }
        if let snapshot { api.serverStore(asset: snapshot, data: Data("snapshot \(title)".utf8)) }
        api.serverSave(page: SharedPageChange(id: id, seq: 0, mode: .own, authorID: ann, version: version,
                                              doc: SharedPageDoc(memory: memory), snapshotAssetID: snapshot),
                       in: collection)
        return id
    }

    /// Ann's collection with the caller in it as an editor, pulled here.
    func joined(_ engine: SharingEngine, pages: [String] = []) async -> UUID {
        let collection = UUID()
        api.serverCreate(collection, title: "Lisbon", owner: ann, members: [ann: .owner, me: .editor])
        for title in pages { annSaves(title, in: collection) }
        await engine.pull(.joined)
        return collection
    }

    func titles(_ engine: SharingEngine, _ collection: UUID) -> [String] {
        (engine.library.collection(collection)?.pages ?? []).map(\.doc.memory.title).sorted()
    }

    func syncs() -> Int { api.calls.filter { $0 == "POST sync" }.count }
}

/// ios #316 part 5: the pull. Per-collection cursors, stale versions
/// ignored, `removed`, `resync`, `has_more`, and no call at all while the
/// account is in no shared collection.
final class SharingSyncTests: SharingSyncCase {
    // MARK: The gate

    func testNoCallAtAllWhileInNoSharedCollection() async {
        unmetered = true
        let engine = engine()
        for reason: SharingEngine.PullReason in [.foreground, .home, .refresh, .collectionOnScreen, .afterWrite] {
            await engine.pull(reason)
        }
        await engine.drain()
        await engine.downloadSnapshots()
        await engine.downloadRest()
        XCTAssertEqual(api.calls, [], "the database sleeps while nobody shares (api #169)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "nothing written either")
    }

    func testSignedOutNothingIsPulled() async {
        let engine = SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { nil },
                                   runsOnItsOwn: false)
        api.serverCreate(UUID(), title: "Lisbon", owner: ann, members: [ann: .owner, me: .editor])
        await engine.pull(.joined)
        XCTAssertEqual(api.calls, [])
    }

    // MARK: Applying changes

    func testAJoinedCollectionComesWholeAndLaterPullsSendItsCursor() async throws {
        let engine = engine()
        let collection = await joined(engine, pages: ["Tram", "Belem"])
        let pulled = try XCTUnwrap(engine.library.collection(collection))
        XCTAssertEqual(pulled.title, "Lisbon")
        XCTAssertEqual(pulled.role, .editor)
        XCTAssertEqual(pulled.ownerID, ann)
        XCTAssertEqual(Set(pulled.members.map(\.userID)), [ann, me])
        XCTAssertEqual(titles(engine, collection), ["Belem", "Tram"])
        XCTAssertEqual(pulled.cursor, 3)
        XCTAssertEqual(engine.library.accountID, me, "the library is this account's now")

        let tram = try XCTUnwrap(pulled.pages.first { $0.doc.memory.title == "Tram" })
        annSaves("Tram 28", in: collection, id: tram.id, version: 2)
        annSaves("Alfama", in: collection)
        await engine.pull(.refresh)

        XCTAssertEqual(api.lastCursors, [collection: 3])
        XCTAssertEqual(titles(engine, collection), ["Alfama", "Belem", "Tram 28"])
        XCTAssertEqual(engine.library.collection(collection)?.cursor, 5)
        XCTAssertEqual(engine.library.collection(collection)?.pages.first { $0.id == tram.id }?.version, 2)
        XCTAssertEqual(engine.library.collection(collection)?.pages.first { $0.id == tram.id }?.lastSeenVersion, 0,
                       "new to the reader until opened")
    }

    func testAnOlderVersionThanThePhonesIsIgnored() async throws {
        let engine = engine()
        let collection = await joined(engine)
        let page = UUID()
        annSaves("v3", in: collection, id: page, version: 3)
        await engine.pull(.refresh)
        annSaves("v2", in: collection, id: page, version: 2)
        await engine.pull(.refresh)
        XCTAssertEqual(titles(engine, collection), ["v3"])
        XCTAssertEqual(engine.library.collection(collection)?.pages.first?.version, 3)
    }

    func testAPageWithASaveWaitingHereKeepsThePhonesCopy() async throws {
        let engine = engine()
        let collection = await joined(engine)
        let mine = SharedPage(id: UUID(), author: me, doc: SharedPageDoc(memory: Memory(title: "mine, unsent")))
        api.failures["PUT page"] = [.network(.offline)]
        engine.savePage(mine, in: collection)
        await engine.drain()
        // The same writer's other phone saved it meanwhile.
        api.serverSave(page: SharedPageChange(id: mine.id, seq: 0, mode: .own, authorID: me, version: 1,
                                              doc: SharedPageDoc(memory: Memory(title: "other phone"))),
                       in: collection)
        await engine.pull(.refresh)
        XCTAssertEqual(titles(engine, collection), ["mine, unsent"], "the outbox sends it; the newest save wins")
    }

    func testADeletedPageGoesWithItsFiles() async throws {
        unmetered = true
        let engine = engine()
        let collection = await joined(engine)
        let photo = UUID()
        let page = annSaves("Tram", in: collection, photo: photo)
        await engine.pull(.refresh)
        XCTAssertTrue(engine.store.hasMedia("\(photo.uuidString).jpg"))

        api.serverDelete(page: page, in: collection)
        await engine.pull(.refresh)
        XCTAssertEqual(titles(engine, collection), [])
        XCTAssertFalse(engine.store.hasMedia("\(photo.uuidString).jpg"))
    }

    // MARK: removed, resync, has_more

    func testRemovedDropsTheCollectionItsWaitingWritesAndFilesWithANotice() async throws {
        unmetered = true
        let engine = engine()
        let collection = await joined(engine)
        let photo = UUID()
        annSaves("Tram", in: collection, photo: photo)
        await engine.pull(.refresh)
        api.failures["PUT page"] = [.refused(status: 422, reason: .invalidDoc, detail: nil)]
        engine.savePage(SharedPage(id: UUID(), author: me, doc: SharedPageDoc(memory: Memory(title: "x"))),
                        in: collection)
        await engine.drain()
        XCTAssertEqual(engine.library.outbox.count, 1)

        api.serverRemoveMe(from: collection, why: .removed)
        await engine.pull(.refresh)

        XCTAssertNil(engine.library.collection(collection))
        XCTAssertEqual(engine.library.outbox, [])
        XCTAssertFalse(engine.store.hasMedia("\(photo.uuidString).jpg"))
        XCTAssertEqual(engine.library.removals,
                       [SharedRemoval(collectionID: collection, title: "Lisbon", why: .removed)])

        let callsBefore = api.calls.count
        await engine.pull(.refresh)
        XCTAssertEqual(api.calls.count, callsBefore, "in no shared collection now: no more calls")
    }

    func testADeletedCollectionReadsAsDeleted() async throws {
        let engine = engine()
        let collection = await joined(engine)
        api.serverRemoveMe(from: collection, why: .deleted)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.removals.map(\.why), [.deleted])
    }

    /// The feed before the cursor is gone, so is A's deletion: `page_ids`
    /// says which pages there are, over every `has_more` round.
    func testAResyncDropsPagesTheServerHasNotButKeepsUnsentOnes() async throws {
        let engine = engine()
        let collection = await joined(engine, pages: ["A", "B", "C"])
        let pageA = try XCTUnwrap(engine.library.collection(collection)?.pages.first { $0.doc.memory.title == "A" })
        let unsent = SharedPage(id: UUID(), author: me, doc: SharedPageDoc(memory: Memory(title: "D, unsent")))
        api.failures["PUT page"] = [.network(.offline)]
        engine.savePage(unsent, in: collection)
        await engine.drain()

        api.serverDelete(page: pageA.id, in: collection)
        annSaves("E", in: collection)
        annSaves("F", in: collection)
        api.serverPruneFeed(of: collection)
        api.pageLimit = 1
        let before = syncs()
        await engine.pull(.refresh)

        XCTAssertEqual(syncs() - before, 2, "has_more: asked again")
        XCTAssertEqual(titles(engine, collection), ["B", "C", "D, unsent", "E", "F"])
    }

    /// A phone new to the collection whose feed was pruned: every page, in
    /// rounds, each round a resync again (its cursor is still before the
    /// feed), and it ends.
    func testAResyncFromNothingEndsAndKeepsEveryPage() async throws {
        let collection = UUID()
        api.serverCreate(collection, title: "Lisbon", owner: ann, members: [ann: .owner, me: .editor])
        for title in ["1", "2", "3", "4"] { annSaves(title, in: collection) }
        api.serverPruneFeed(of: collection)
        api.pageLimit = 1
        let engine = engine()
        await engine.pull(.joined)
        XCTAssertEqual(titles(engine, collection), ["1", "2", "3", "4"])
        XCTAssertEqual(syncs(), 4)
    }

    func testHasMoreAsksAgainUntilEveryPageIsIn() async throws {
        api.pageLimit = 2
        let engine = engine()
        let collection = await joined(engine, pages: ["1", "2", "3", "4", "5"])
        XCTAssertEqual(titles(engine, collection), ["1", "2", "3", "4", "5"])
        XCTAssertEqual(syncs(), 3)
        XCTAssertEqual(engine.library.collection(collection)?.cursor, 6)
    }

    func testACollectionMadeHereSendsNoCursorUntilTheServerHasIt() async throws {
        let engine = engine()
        let collection = try XCTUnwrap(engine.createCollection(title: "Porto"))
        await engine.pull(.refresh)
        XCTAssertEqual(api.lastCursors, [:])
        XCTAssertNotNil(engine.library.collection(collection), "not taken for gone")

        await engine.drain()
        await engine.pull(.refresh)
        XCTAssertEqual(api.lastCursors, [collection: 0])
        XCTAssertEqual(engine.library.collection(collection)?.cursor, 2)
        XCTAssertEqual(engine.library.removals, [])
    }
}

/// Sleeps that end when the test says.
@MainActor
final class Sleeps {
    var waiting: [CheckedContinuation<Void, Error>] = []
    var asked: [TimeInterval] = []

    func sleep(_ seconds: TimeInterval) async throws {
        asked.append(seconds)
        try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    func wakeAll() {
        let woken = waiting
        waiting = []
        for continuation in woken { continuation.resume() }
    }
}

/// Lets the main actor's other tasks run until `condition` holds.
@MainActor
func eventually(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<2000 where !condition() {
        await Task.yield()
    }
    XCTAssertTrue(condition(), "never happened", file: file, line: line)
}
