import XCTest
@testable import MiraNoteKit

/// ios #350: the writer deleting a page here takes their draft of it and
/// the files only that draft named: they chose to remove it. A page
/// someone else deleted keeps the draft for Daily Log, as before (ios
/// #340).
final class SharedDraftDeleteTests: SharedTogetherCase {
    /// Sam's photo on "Sintra", which the writer started together; Ann's
    /// "Tram 28" photo, on her own page. Both files are on this phone.
    var hill = ""
    var tram = ""

    /// Lisbon, Ann's, with Sam and the writer as editors: "Sintra", made
    /// together, the writer's line and Sam's line and photo; "Tram 28",
    /// Ann's own page with a photo. Pulled here; then the writer edits
    /// Sintra, adds a line, and leaves without Save: a draft.
    func lisbonWithADraft(_ engine: SharingEngine) async throws -> Memory {
        api.serverSetName("Ann Lee", for: ann)
        api.serverSetName("Sam Park", for: sam)
        api.serverCreate(lisbon, title: "Lisbon", owner: ann, members: [ann: .owner, sam: .editor, me: .editor])
        hill = try file(on: engine)
        tram = try file(on: engine)
        let fog = line("Sintra in the fog", top: 60), lost = line("We got lost twice", top: 140)
        let photo = picture(hill, top: 320)
        let doc = SharedPageDoc(memory: Memory(id: sintra, title: "Sintra in the fog", items: [fog, lost, photo]),
                                authors: [fog.id.uuidString: me, lost.id.uuidString: sam, photo.id.uuidString: sam])
        api.serverSave(page: SharedPageChange(id: sintra, seq: 0, mode: .together, authorID: me, version: 1,
                                              doc: doc, updatedBy: sam), in: lisbon)
        let tramPage = SharedPageDoc(memory: Memory(title: "Tram 28", items: [picture(tram, top: 200)]))
        api.serverSave(page: SharedPageChange(id: UUID(), seq: 0, mode: .own, authorID: ann, version: 1,
                                              doc: tramPage), in: lisbon)
        await engine.pull(.joined)

        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        var memory = opening.memory
        memory.items.append(line("Tiles everywhere", top: 480))
        // However it came to: the draft names Ann's photo too.
        memory.items.append(picture(tram, top: 600))
        memory.isDraft = true
        engine.keepDraft(memory, of: opening)
        return memory
    }

    /// A photo the server and this phone have.
    func file(on engine: SharingEngine) throws -> String {
        let id = UUID()
        let bytes = SharedImageFixtures.png(alpha: false)
        api.serverStore(asset: id, data: bytes)
        try engine.store.saveMedia(bytes, fileName: "\(id.uuidString).png")
        return "\(id.uuidString).png"
    }

    func picture(_ fileName: String, top: CGFloat) -> CanvasItem {
        CanvasItem(content: .image(ImageRef(displayName: "photo", fileName: fileName)),
                   position: CGPoint(x: 180, y: top), size: CGSize(width: 200, height: 150))
    }

    /// Sam takes his photo off Sintra on his phone: once pulled here,
    /// only the writer's draft names it.
    func samTakesHisPhotoOff(_ engine: SharingEngine) async throws {
        try api.serverEdit(page: sintra, in: lisbon, by: sam) { memory in
            memory.items.removeAll {
                if case .image = $0.content { return true }
                return false
            }
        }
        await engine.pull(.refresh)
        XCTAssertEqual(stored(engine)?.version, 2)
        XCTAssertTrue(engine.store.hasMedia(hill), "kept for the draft")
    }

    // MARK: Deleted here

    func testDeletingAPageHereDropsItsDraftAndTheFilesOnlyItNamed() async throws {
        let engine = engine()
        _ = try await lisbonWithADraft(engine)
        try await samTakesHisPhotoOff(engine)

        try engine.deletePage(sintra, in: lisbon)

        XCTAssertNil(stored(engine))
        XCTAssertNil(engine.draft(of: sintra), "the draft goes with the page")
        XCTAssertTrue(engine.rescues.isEmpty, "nothing for Daily Log: the writer chose to remove it")
        XCTAssertTrue(SharedStore(directory: folder).load().drafts.isEmpty, "written through")
        XCTAssertFalse(engine.store.hasMedia(hill), "the photo only the draft named goes")
        XCTAssertTrue(engine.store.hasMedia(tram), "a file another page names stays")
        await engine.drain()
        XCTAssertNil(api.serverPage(sintra, in: lisbon), "deleted for everyone")
    }

    func testDeletingAPageHereKeepsAnotherPagesDraft() async throws {
        let engine = engine()
        _ = try await lisbonWithADraft(engine)
        let pena = UUID()
        let doc = SharedPageDoc(memory: Memory(id: pena, title: "Pena", items: [line("Yellow walls", top: 60)]))
        api.serverSave(page: SharedPageChange(id: pena, seq: 0, mode: .together, authorID: me, version: 1,
                                              doc: doc), in: lisbon)
        await engine.pull(.refresh)
        let opening = try XCTUnwrap(engine.beginEdit(pena, in: lisbon))
        var memory = opening.memory
        memory.items.append(picture(hill, top: 300))
        engine.keepDraft(memory, of: opening)
        try await samTakesHisPhotoOff(engine)

        try engine.deletePage(sintra, in: lisbon)

        XCTAssertNil(engine.draft(of: sintra))
        XCTAssertEqual(engine.draft(of: pena)?.memory, memory, "Pena's draft stays")
        XCTAssertTrue(engine.store.hasMedia(hill), "Pena's draft still names Sam's photo")
    }

    // MARK: Deleted by someone else (as before)

    func testAPageSomeoneElseDeletedKeepsTheDraftForDailyLog() async throws {
        let engine = engine()
        let memory = try await lisbonWithADraft(engine)
        try await samTakesHisPhotoOff(engine)

        api.serverDelete(page: sintra, in: lisbon)
        await engine.pull(.refresh)

        XCTAssertNil(stored(engine))
        XCTAssertNil(engine.draft(of: sintra))
        let rescue = try XCTUnwrap(engine.rescues.first, "kept for Daily Log")
        XCTAssertEqual(rescue.memory, memory)
        XCTAssertFalse(rescue.saved, "filed as a draft")
        XCTAssertEqual(rescue.pageTitle, "Sintra in the fog")
        XCTAssertTrue(engine.store.hasMedia(hill), "the app copies it into the journal first")

        engine.rescued(rescue.id)
        XCTAssertFalse(engine.store.hasMedia(hill), "filed: it goes")
        XCTAssertTrue(engine.store.hasMedia(tram))
    }
}
