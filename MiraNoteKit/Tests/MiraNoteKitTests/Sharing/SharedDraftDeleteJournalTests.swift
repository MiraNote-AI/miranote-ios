import XCTest
@testable import MiraNoteKit

/// ios #350, the journal's side: the files the editor added to a draft
/// are in the journal's folders. A page the writer deletes here hands its
/// draft to the app once (`takeDroppedDrafts`), which forgets those files
/// (`forgetFiles`) unless a journal page, a favorite or something shared
/// (`namedFiles`) still names them. A page that went any other way hands
/// nothing: its draft is filed in Daily Log.
final class SharedDraftDeleteJournalTests: SharedTogetherCase {
    var favorites: StickerFavoritesStore!

    override func setUp() async throws {
        try await super.setUp()
        favorites = StickerFavoritesStore(url: root.appendingPathComponent("favorites.json"))
    }

    /// Lisbon with "Sintra" and "Pena", both made together and started by
    /// the writer (an editor), pulled here.
    func lisbonWithTwoPages(_ engine: SharingEngine, pena: UUID) async {
        api.serverCreate(lisbon, title: "Lisbon", owner: ann, members: [ann: .owner, me: .editor])
        for (id, title) in [(sintra, "Sintra"), (pena, "Pena")] {
            let doc = SharedPageDoc(memory: Memory(id: id, title: title, items: [line(title, top: 60)]))
            api.serverSave(page: SharedPageChange(id: id, seq: 0, mode: .together, authorID: me, version: 1,
                                                  doc: doc), in: lisbon)
        }
        await engine.pull(.joined)
    }

    /// The editor's draft of `pageID`, with `images` and `sounds` added
    /// (files in the journal's folders, as the editor saves them).
    @discardableResult
    func draft(_ engine: SharingEngine, of pageID: UUID, images: [String], sounds: [String] = []) throws -> Memory {
        let opening = try XCTUnwrap(engine.beginEdit(pageID, in: lisbon))
        var memory = opening.memory
        memory.items += images.map { CanvasItem(content: .image(ImageRef(displayName: "photo", fileName: $0)),
                                                position: CGPoint(x: 180, y: 300)) }
        memory.items += sounds.map { CanvasItem(content: .sound(SoundClip(duration: 3, fileName: $0)),
                                                position: CGPoint(x: 180, y: 400)) }
        memory.isDraft = true
        engine.keepDraft(memory, of: opening)
        return memory
    }

    func testTheDraftsOwnNewFilesLeaveTheJournalUnlessSomethingStillNamesThem() async throws {
        let engine = engine()
        let pena = UUID()
        await lisbonWithTwoPages(engine, pena: pena)
        let photo = try images.save(Data([1]), id: UUID())
        let clip = try sounds.save(Data([2]), id: UUID())
        let onTheShelf = try images.save(Data([3]), id: UUID())
        let favorite = try images.save(Data([4]), id: UUID())
        let alsoInPena = try images.save(Data([5]), id: UUID())
        favorites.add(GeneratedSticker(prompt: "cat", symbolName: "photo", fileName: favorite, kind: .image))
        let shelf = Memory(title: "Lunch", items: [CanvasItem(content: .image(ImageRef(displayName: "photo",
                                                                                         fileName: onTheShelf)),
                                                              position: .zero)])
        let journal = HomeViewModel(store: InMemoryCollectionStore(
            collections: [MemoryCollection(title: "Daily Log", memories: [shelf])]))
        let memory = try draft(engine, of: sintra, images: [photo, onTheShelf, favorite, alsoInPena], sounds: [clip])
        try draft(engine, of: pena, images: [alsoInPena])

        try engine.deletePage(sintra, in: lisbon)
        let dropped = engine.takeDroppedDrafts()
        XCTAssertEqual(dropped, [memory], "handed to the app")
        XCTAssertEqual(engine.takeDroppedDrafts(), [], "once")
        for draft in dropped {
            journal.forgetFiles(of: draft, images: images, sounds: sounds, favorites: favorites,
                                keeping: engine.namedFiles)
        }

        XCTAssertFalse(images.exists(fileName: photo), "the draft's own photo goes")
        XCTAssertFalse(sounds.exists(fileName: clip), "the draft's own clip goes")
        XCTAssertTrue(images.exists(fileName: onTheShelf), "a journal page names it")
        XCTAssertTrue(images.exists(fileName: favorite), "a favorite")
        XCTAssertTrue(images.exists(fileName: alsoInPena), "Pena's draft names it")
        XCTAssertNotNil(engine.draft(of: pena))
    }

    func testAPageThatWentAnyOtherWayHandsNothing() async throws {
        let engine = engine()
        let pena = UUID()
        await lisbonWithTwoPages(engine, pena: pena)
        let photo = try images.save(Data([1]), id: UUID())
        try draft(engine, of: sintra, images: [photo])
        try draft(engine, of: pena, images: [])

        api.serverDelete(page: sintra, in: lisbon)
        await engine.pull(.refresh)
        // Ann deletes Pena with a save of it waiting here: the save meets 404.
        let opening = try XCTUnwrap(engine.beginEdit(pena, in: lisbon))
        var memory = opening.memory
        memory.items.append(line("Yellow walls", top: 200))
        let copy = try copier.edit(memory, of: try XCTUnwrap(engine.library.collection(lisbon)?.pages.first {
            $0.id == pena
        }), base: opening.base.doc)
        engine.saveEdit(copy, of: opening)
        api.serverDelete(page: pena, in: lisbon)
        await engine.drain()

        XCTAssertEqual(engine.takeDroppedDrafts(), [], "nothing to forget")
        XCTAssertEqual(engine.rescues.count, 2, "both kept for Daily Log")
        XCTAssertTrue(images.exists(fileName: photo))
    }
}
