import XCTest
@testable import MiraNoteKit

/// ios #340 part 3 (design.md 2.1, 2.2 and 5.3): a page made together
/// saved from the editor goes on the version the editor opened; a 409
/// fetches the server's page, merges, draws the page again and saves on
/// that version, at most three times per attempt; a page gone on the
/// server is not made again.
final class SharedTogetherSaveTests: SharedTogetherCase {
    func testOneConflictIsMergedAndSavedOnTheirVersion() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let opening = try edit(engine, { $0.items.append(line("Tiles everywhere", top: 400)) },
                               beforeSave: { try samAdds("The sun came out") })
        XCTAssertEqual(opening.base.version, 1)
        XCTAssertEqual(stored(engine)?.version, 1, "the save goes on the version the editor opened")
        XCTAssertEqual(stored(engine)?.pendingBase?.version, 1)

        await engine.drain()

        let server = try XCTUnwrap(api.serverPage(sintra, in: lisbon))
        XCTAssertEqual(server.version, 3, "Sam's v2, then the merged save")
        XCTAssertEqual(Set(words(server.doc)), ["Sintra in the fog", "We got lost twice", "The sun came out",
                                                "Tiles everywhere"])
        XCTAssertEqual(author(of: "The sun came out", in: server.doc), sam)
        XCTAssertEqual(author(of: "Tiles everywhere", in: server.doc), me)
        XCTAssertEqual(author(of: "Sintra in the fog", in: server.doc), ann)
        XCTAssertEqual(server.updatedBy, me)
        XCTAssertEqual(api.calls.filter { $0 == "GET page" }.count, 1, "theirs fetched once (route 14)")
        XCTAssertEqual(putPages(), 2)

        let page = try XCTUnwrap(stored(engine))
        XCTAssertEqual(page.version, 3)
        XCTAssertNil(page.pendingBase, "the merged page is the new base once it is up")
        XCTAssertEqual(page.status, .synced)
        XCTAssertEqual(page.doc, server.doc)
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(engine.takeMergeNotice(for: sintra)?.savers, [sam], "Sam also changed this page")
        XCTAssertNil(engine.takeMergeNotice(for: sintra), "said once")

        XCTAssertEqual(drawn.count, 1, "the merged page was drawn again")
        XCTAssertEqual(words(SharedPageDoc(memory: drawn[0])).count, 4)
        let snapshot = try XCTUnwrap(server.snapshotAssetID)
        XCTAssertFalse(server.snapshotStale)
        XCTAssertNotNil(api.assets[snapshot], "uploaded before the page named it")
        XCTAssertEqual(api.registered[snapshot]?.kind, .snapshot)
    }

    func testTheTitleAndBodyAreComposedAgainFromTheMergedElements() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        try edit(engine, { $0.items.append(line("Tiles everywhere", top: 400)) }, beforeSave: {
            try api.serverEdit(page: sintra, in: lisbon, by: sam) { memory in
                memory.items.append(CanvasItem(content: .text(TextBlock(text: "SINTRA", pointSize: 40)),
                                               position: CGPoint(x: 180, y: 20), size: CGSize(width: 260, height: 60)))
                memory.title = "SINTRA"
            }
        })
        await engine.drain()
        let memory = try XCTUnwrap(api.serverPage(sintra, in: lisbon)?.doc?.memory)
        XCTAssertEqual(memory.title, "SINTRA", "the largest words name the page, as Save composes it")
        XCTAssertEqual(memory.body, "Sintra in the fog\n\nWe got lost twice\n\nTiles everywhere")
    }

    func testAPageNobodyElseSavedGoesUpWithoutAMerge() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        try edit(engine, { $0.items.append(line("Tiles everywhere", top: 400)) })
        await engine.drain()
        XCTAssertEqual(api.serverPage(sintra, in: lisbon)?.version, 2)
        XCTAssertEqual(putPages(), 1)
        XCTAssertFalse(api.calls.contains("GET page"))
        XCTAssertNil(engine.takeMergeNotice(for: sintra), "no toast without someone else's save")
    }

    func testThreeConflictsWaitThenALaterAttemptMergesAgainAndSaves() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        try edit(engine, { $0.items.append(line("Tiles everywhere", top: 400)) })
        var sams = 0
        api.gate = { [unowned self] route in
            guard route == "PUT page", sams < 4 else { return }
            sams += 1
            _ = try? samAdds("Sam \(sams)", top: 300 + CGFloat(sams) * 40)
        }

        await engine.drain()

        XCTAssertEqual(sams, 4, "someone saved first four times")
        XCTAssertEqual(putPages(), 4, "the first save and three merged ones")
        XCTAssertEqual(api.calls.filter { $0 == "GET page" }.count, 3, "three merges, then it waits")
        XCTAssertEqual(api.serverPage(sintra, in: lisbon)?.updatedBy, sam, "not up yet")
        let waiting = try XCTUnwrap(engine.library.outbox.first { $0.pageID == sintra })
        XCTAssertEqual(waiting.conflicted, true)
        XCTAssertNil(waiting.failure, "nothing is dropped or stopped")
        let page = try XCTUnwrap(stored(engine))
        XCTAssertEqual(engine.library.state(of: page, in: lisbon, online: true), .notSavedYet,
                       "Couldn't save yet. Will try again.")
        XCTAssertEqual(page.version, 4, "merged onto Sam's third save")
        XCTAssertTrue(words(page.doc).contains("Tiles everywhere"))

        clock.addTimeInterval(SharingEngine.backoff(attempts: 1) + 1)
        await engine.drain()

        let server = try XCTUnwrap(api.serverPage(sintra, in: lisbon))
        XCTAssertEqual(server.updatedBy, me)
        XCTAssertEqual(server.version, 6)
        XCTAssertEqual(Set(words(server.doc)), ["Sintra in the fog", "We got lost twice", "Sam 1", "Sam 2", "Sam 3",
                                                "Sam 4", "Tiles everywhere"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(stored(engine)?.status, .synced)
        XCTAssertEqual(engine.takeMergeNotice(for: sintra)?.savers, [sam], "Sam once, however many saves")
    }

    func testAFileThatDidNotComeDownKeepsTheOldSnapshotAndSaysItIsStale() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        var memory = opening.memory
        memory.items.append(line("Tiles everywhere", top: 400))
        var copy = try copier.edit(memory, of: try XCTUnwrap(stored(engine)), base: opening.base.doc)
        try copier.addSnapshot(SharedImageFixtures.png(alpha: false), to: &copy)
        let mine = try XCTUnwrap(copy.page.snapshotAssetID)
        engine.saveEdit(copy, of: opening)
        let photo = UUID()
        api.serverStore(asset: photo, data: SharedImageFixtures.png(alpha: false, red: 0.2))
        try api.serverEdit(page: sintra, in: lisbon, by: sam) {
            $0.items.append(CanvasItem(content: .image(ImageRef(displayName: "sun", fileName: "\(photo).png")),
                                       position: CGPoint(x: 180, y: 500)))
        }
        api.failures["GET storage"] = [.network(.offline)]

        await engine.drain()

        let server = try XCTUnwrap(api.serverPage(sintra, in: lisbon))
        XCTAssertEqual(server.version, 3)
        XCTAssertTrue(server.snapshotStale, "snapshot_stale: true")
        XCTAssertEqual(server.snapshotAssetID, mine, "the old snapshot stays")
        XCTAssertTrue(drawn.isEmpty, "nothing drawn without Sam's photo")
        XCTAssertEqual(server.doc?.memory.items.count, 4, "the photo is kept all the same")
        XCTAssertEqual(stored(engine)?.snapshotStale, true)
    }

    func testAPageMadeTogetherGoneOnTheServerIsNotMadeAgainAndTheEditIsKept() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let photo = try images.save(SharedImageFixtures.png(alpha: false), id: UUID())
        try edit(engine, { memory in
            memory.items.append(line("Tiles everywhere", top: 400))
            memory.items.append(CanvasItem(content: .image(ImageRef(displayName: "tiles", fileName: photo)),
                                           position: CGPoint(x: 180, y: 500)))
        }, beforeSave: { api.serverDelete(page: sintra, in: lisbon) })

        await engine.drain()

        XCTAssertNil(api.serverPage(sintra, in: lisbon), "not made again")
        XCTAssertNil(stored(engine), "it leaves this phone")
        XCTAssertTrue(engine.library.outbox.isEmpty)
        let rescue = try XCTUnwrap(engine.rescues.first)
        XCTAssertEqual(engine.rescues.count, 1)
        XCTAssertEqual(rescue.pageTitle, "Sintra in the fog")
        XCTAssertEqual(rescue.collectionTitle, "Lisbon")
        XCTAssertTrue(rescue.saved)
        XCTAssertTrue(words(SharedPageDoc(memory: rescue.memory)).contains("Tiles everywhere"))
        for name in rescue.memory.imageFileNames {
            XCTAssertTrue(FileManager.default.fileExists(atPath: media.appendingPathComponent(name).path),
                          "its files stay until the journal has them")
        }

        engine.rescued(rescue.id)
        XCTAssertTrue(engine.rescues.isEmpty)
        for name in rescue.memory.imageFileNames {
            XCTAssertFalse(FileManager.default.fileExists(atPath: media.appendingPathComponent(name).path))
        }
    }

    func testTheFakeAnswersASaveOfADeletedPage404AsTheApiDoes() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let doc = try XCTUnwrap(api.serverPage(sintra, in: lisbon)?.doc)
        api.serverDelete(page: sintra, in: lisbon)
        do {
            _ = try await api.putPage(sintra, in: lisbon, save: PageSave(baseVersion: 1, mode: .together, doc: doc,
                                                                         snapshotAssetID: nil))
            XCTFail("saved")
        } catch {
            XCTAssertEqual(SharingError(error), .refused(status: 404, reason: .notFound, detail: nil))
        }
        XCTAssertNil(api.serverPage(sintra, in: lisbon))
    }
}
