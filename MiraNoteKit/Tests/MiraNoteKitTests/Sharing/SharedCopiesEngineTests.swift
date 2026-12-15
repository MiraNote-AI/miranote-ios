import XCTest
@testable import MiraNoteKit

/// ios #320 in the engine (design.md 1.4, 1.8, 4.5): a copy shows at once
/// and goes through the outbox; `origins` records it; Update sends a new
/// version of the same page with only its changed files; "Remove there
/// too" deletes the copies; a refused create takes its copies with it.
@MainActor
final class SharedCopiesEngineTests: XCTestCase {
    let me = "00000000-0000-4000-8000-000000000001"
    var root: URL!
    var api: FakeSharingAPI!
    var engine: SharingEngine!
    var images: ImageFileStore!
    var sounds: SoundFileStore!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    var folder: URL { root.appendingPathComponent("Shared", isDirectory: true) }
    var media: URL { folder.appendingPathComponent("media", isDirectory: true) }
    var copier: SharedPageCopier { SharedPageCopier(images: images, sounds: sounds, media: media, me: me) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("copies-\(UUID().uuidString)")
        images = ImageFileStore(directory: root.appendingPathComponent("MiraNoteImages"), sharedMedia: media)
        sounds = SoundFileStore(directory: root.appendingPathComponent("MiraNoteSounds"), sharedMedia: media)
        api = FakeSharingAPI(me: me)
        engine = SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { [unowned self] in me },
                               now: { [unowned self] in clock }, runsOnItsOwn: false)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A saved page with two photos and a sticker.
    func original(savedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)) throws -> Memory {
        let tram = try images.save(SharedImageFixtures.jpegWithEveryMetadataBlock(), id: UUID())
        let hill = try images.save(SharedImageFixtures.png(alpha: false), id: UUID())
        let sticker = try images.save(SharedImageFixtures.png(alpha: true), id: UUID())
        return Memory(title: "Tram 28", savedAt: savedAt, items: [
            CanvasItem(content: .image(ImageRef(displayName: "tram", fileName: tram, summary: "a tram")),
                       position: .zero),
            CanvasItem(content: .image(ImageRef(displayName: "hill", fileName: hill)), position: .zero),
            CanvasItem(content: .sticker(GeneratedSticker(prompt: "bell", symbolName: "bell", fileName: sticker)),
                       position: .zero),
            CanvasItem(content: .text(TextBlock(text: "up we go")), position: .zero)
        ])
    }

    func copy(_ memory: Memory, replacing previous: SharedPage? = nil,
              snapshot: Data = SharedImageFixtures.png(alpha: false)) throws -> SharedPageCopier.Copy {
        var copy = try copier.copy(memory, replacing: previous, now: clock)
        try copier.addSnapshot(snapshot, to: &copy, replacing: previous)
        return copy
    }

    func exists(_ fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: media.appendingPathComponent(fileName).path)
    }

    // MARK: Adding

    func testACopyShowsAtOnceUploadingAndTheServerTakesItWithEveryAuthor() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        let copy = try copy(page)
        XCTAssertTrue(engine.add(copy, of: page, to: lisbon))

        let shown = try XCTUnwrap(engine.library.collection(lisbon)?.pages.first)
        XCTAssertEqual(shown.id, copy.page.id)
        XCTAssertEqual(engine.library.state(of: shown, in: lisbon, online: true), .uploading(sent: 0, total: 4),
                       "two photos, the sticker and the snapshot")
        XCTAssertEqual(engine.library.origins[page.id.uuidString],
                       [SharedOrigin(collectionID: lisbon, pageID: copy.page.id, copiedSavedAt: page.savedAt)])
        XCTAssertEqual(engine.copies(of: page.id).map(\.pageID), [copy.page.id])
        XCTAssertEqual(engine.staleCopies(of: page), [])

        await engine.drain()

        XCTAssertEqual(api.calls, ["PUT collection"] + Array(repeating: ["POST asset", "PUT storage"], count: 4)
            .flatMap { $0 } + ["PUT page"])
        let server = try XCTUnwrap(api.serverPage(copy.page.id, in: lisbon))
        XCTAssertEqual(server.version, 1)
        XCTAssertEqual(server.snapshotAssetID, copy.page.snapshotAssetID)
        XCTAssertEqual(server.doc?.authors.count, 4)
        for file in copy.newFiles { XCTAssertEqual(api.registered[file.assetID]?.pageID, copy.page.id) }
        let synced = try XCTUnwrap(engine.library.collection(lisbon)?.pages.first)
        XCTAssertEqual(engine.library.state(of: synced, in: lisbon, online: true), .synced)
    }

    func testTheServerRefusesAPageThatDoesNotNameEveryElementsAuthor() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        var copy = try copy(page)
        copy.page.doc.authors = [:]
        engine.add(copy, of: page, to: lisbon)
        await engine.drain()
        XCTAssertEqual(engine.library.collection(lisbon)?.pages.first?.status, .failed(reason: "author_mismatch"),
                       "as api #175 does: the copy fills `authors`")
    }

    func testAPageStartedInTheCollectionHasNoJournalOriginal() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let started = try original()
        let copy = try copy(started)
        XCTAssertTrue(engine.add(copy, of: nil, to: lisbon))
        XCTAssertTrue(engine.library.origins.isEmpty, "no journal page to point back to")
        XCTAssertEqual(engine.copies(of: started.id), [])
        await engine.drain()
        XCTAssertEqual(api.serverPage(copy.page.id, in: lisbon)?.version, 1)
        XCTAssertEqual(api.serverPage(copy.page.id, in: lisbon)?.authorID, me)
    }

    // MARK: Update

    func testUpdateSendsANewVersionOfTheSamePageAndOnlyTheChangedFiles() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        let first = try copy(page)
        engine.add(first, of: page, to: lisbon)
        await engine.drain()
        let before = api.calls.count

        // The original gets a new second photo and is saved again.
        let newer = try images.save(SharedImageFixtures.png(alpha: false, red: 0.2), id: UUID())
        var edited = page
        edited.items[1] = CanvasItem(content: .image(ImageRef(displayName: "tram again", fileName: newer)),
                                     position: .zero)
        edited.savedAt = page.savedAt?.addingTimeInterval(60)
        let origin = try XCTUnwrap(engine.staleCopies(of: edited).first, "saved after the copy: Update?")
        let previous = try XCTUnwrap(engine.copyPage(origin))

        clock = clock.addingTimeInterval(3600)
        let second = try copy(edited, replacing: previous, snapshot: SharedImageFixtures.jpegWithEveryMetadataBlock())
        XCTAssertEqual(second.page.id, first.page.id)
        XCTAssertEqual(second.page.doc.memory.createdAt, first.page.doc.memory.createdAt, "added when it was added")
        XCTAssertEqual(second.newFiles.map(\.kind), [.photo, .snapshot], "the unchanged photo and sticker stay")
        let kept = Set(first.page.doc.fileNames).intersection(second.page.doc.fileNames)
        XCTAssertEqual(kept.count, 2, "same sha256: same asset id")

        engine.add(second, of: edited, to: lisbon)
        XCTAssertEqual(engine.library.collection(lisbon)?.pages.count, 1)
        XCTAssertEqual(engine.staleCopies(of: edited), [])
        await engine.drain()

        XCTAssertEqual(Array(api.calls[before...]), ["POST asset", "PUT storage", "POST asset", "PUT storage",
                                                    "PUT page"])
        XCTAssertEqual(api.serverPage(first.page.id, in: lisbon)?.version, 2)
        let gone = Set(first.page.doc.fileNames + [first.page.snapshotFileName!])
            .subtracting(second.page.doc.fileNames + [second.page.snapshotFileName!])
        XCTAssertEqual(gone.count, 2, "the replaced photo and the old snapshot")
        for name in gone { XCTAssertFalse(exists(name)) }
        for name in kept { XCTAssertTrue(exists(name)) }
        XCTAssertEqual(engine.library.origins[page.id.uuidString]?.first?.copiedSavedAt, edited.savedAt)
    }

    func testUpdateAfterARefusalSendsAgainWhatTheNewCopyStillNames() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        let first = try copy(page)
        engine.add(first, of: page, to: lisbon)
        api.failures["POST asset"] = [.refused(status: 429, reason: .quotaExceeded(used: 1, limit: 1), detail: nil)]
        await engine.drain()
        XCTAssertEqual(engine.library.collection(lisbon)?.pages.first?.status, .failed(reason: "quota_exceeded"))

        var edited = page
        edited.title = "Tram 28, at night"
        edited.savedAt = page.savedAt?.addingTimeInterval(60)
        let previous = try XCTUnwrap(engine.copyPage(try XCTUnwrap(engine.staleCopies(of: edited).first)))
        engine.add(try copy(edited, replacing: previous), of: edited, to: lisbon)
        XCTAssertFalse(engine.library.outbox.contains { $0.failure != nil }, "Update starts the page afresh")
        await engine.drain()

        let server = try XCTUnwrap(api.serverPage(first.page.id, in: lisbon))
        XCTAssertEqual(server.doc?.memory.title, "Tram 28, at night")
        XCTAssertEqual(server.version, 1)
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testUpdateWhileTheFirstCopyWaitsSendsThePageAfterItsNewFiles() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        let first = try copy(page)
        engine.add(first, of: page, to: lisbon)

        // Still uploading (or offline): the original gets a new second
        // photo and is saved again, and the writer taps Update.
        let newer = try images.save(SharedImageFixtures.png(alpha: false, red: 0.2), id: UUID())
        var edited = page
        edited.items[1] = CanvasItem(content: .image(ImageRef(displayName: "hill again", fileName: newer)),
                                     position: .zero)
        edited.savedAt = page.savedAt?.addingTimeInterval(60)
        let previous = try XCTUnwrap(engine.copyPage(try XCTUnwrap(engine.staleCopies(of: edited).first)))
        let second = try copy(edited, replacing: previous, snapshot: SharedImageFixtures.jpegWithEveryMetadataBlock())
        XCTAssertEqual(second.newFiles.map(\.kind), [.photo, .snapshot])
        engine.add(second, of: edited, to: lisbon)
        await engine.drain()

        XCTAssertEqual(api.calls, ["PUT collection"] + Array(repeating: ["POST asset", "PUT storage"], count: 4)
            .flatMap { $0 } + ["PUT page"], "the kept tram and sticker, the new photo and snapshot, then the page")
        let server = try XCTUnwrap(api.serverPage(first.page.id, in: lisbon))
        XCTAssertEqual(server.version, 1)
        XCTAssertEqual(server.doc, second.page.doc)
        XCTAssertEqual(server.snapshotAssetID, second.page.snapshotAssetID)
        let synced = try XCTUnwrap(engine.library.collection(lisbon)?.pages.first)
        XCTAssertEqual(engine.library.state(of: synced, in: lisbon, online: true), .synced)
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testADraftOrAPageNeverSavedAgainOffersNoUpdate() throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        engine.add(try copy(page), of: page, to: lisbon)
        var draft = page
        draft.savedAt = page.savedAt?.addingTimeInterval(60)
        draft.isDraft = true
        XCTAssertEqual(engine.staleCopies(of: draft), [])
        var unsaved = page
        unsaved.savedAt = nil
        XCTAssertEqual(engine.staleCopies(of: unsaved), [])
    }

    // MARK: Removing

    func testRemoveThereTooDeletesASentCopyAndDropsAnUnsentOne() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        let sent = try copy(page)
        engine.add(sent, of: page, to: lisbon)
        await engine.drain()
        let porto = try XCTUnwrap(engine.createCollection(title: "Porto"))
        let unsent = try copy(page)
        engine.add(unsent, of: page, to: porto)
        XCTAssertEqual(engine.copies(of: page.id).map(\.collectionID), [lisbon, porto])

        engine.removeCopies(of: page.id)

        XCTAssertEqual(engine.library.collection(lisbon)?.pages, [])
        XCTAssertEqual(engine.library.collection(porto)?.pages, [])
        XCTAssertNil(engine.library.origins[page.id.uuidString])
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.createCollection(title: "Porto"),
                                                           .deletePage(pageID: sent.page.id)])
        for name in sent.page.doc.fileNames + unsent.page.doc.fileNames { XCTAssertFalse(exists(name)) }
        for name in page.imageFileNames { XCTAssertTrue(images.exists(fileName: name), "the journal's stay") }

        let before = api.calls.count
        await engine.drain()
        XCTAssertNil(api.serverPage(sent.page.id, in: lisbon))
        XCTAssertEqual(Array(api.calls[before...]).filter { $0 != "PUT collection" }, ["DELETE page"],
                       "the unsent copy never reached the server")
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testACopyDeletedOnTheServerIsNoLongerTheOriginals() async throws {
        let lisbon = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        let page = try original()
        let copy = try copy(page)
        engine.add(copy, of: page, to: lisbon)
        await engine.drain()
        api.serverDelete(page: copy.page.id, in: lisbon)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.copies(of: page.id), [])
        XCTAssertNil(engine.library.origins[page.id.uuidString])
    }

    func testARefusedCreateTakesTheCopiesQueuedInItAndTheJournalKeepsTheOriginal() async throws {
        let porto = try XCTUnwrap(engine.createCollection(title: "Porto"))
        let page = try original()
        let copy = try copy(page)
        engine.add(copy, of: page, to: porto)
        api.failures["PUT collection"] = [.refused(status: 409, reason: .collectionLimit, detail: nil)]
        await engine.drain()
        let refused = try XCTUnwrap(engine.refusedTitles.first)

        await engine.giveUp(refused.id)

        XCTAssertNil(engine.library.collection(porto))
        XCTAssertNil(engine.library.origins[page.id.uuidString])
        XCTAssertTrue(engine.library.outbox.isEmpty)
        for name in copy.page.doc.fileNames { XCTAssertFalse(exists(name)) }
        for name in page.imageFileNames { XCTAssertTrue(images.exists(fileName: name)) }
    }
}
