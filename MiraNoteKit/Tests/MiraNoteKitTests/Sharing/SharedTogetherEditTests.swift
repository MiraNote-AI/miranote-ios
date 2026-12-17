import ImageIO
import XCTest
@testable import MiraNoteKit

/// ios #340 part 3 (design.md 1.6, 1.8, 2.1 and 2.3): who may open the
/// editor; what it opens; presence and the 10 s pulls while it is open;
/// "Sam saved changes"; drafts kept here; an own page gone on the server;
/// copies made together.
final class SharedTogetherEditTests: SharedTogetherCase {
    // MARK: Who edits, and what opens

    func testOwnerAndEditorsEditAPageMadeTogetherAndViewersAndOwnPagesNever() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let collection = try XCTUnwrap(engine.library.collection(lisbon))
        let page = try XCTUnwrap(stored(engine))
        XCTAssertTrue(engine.canEdit(page, in: collection))
        var owner = collection
        owner.role = .owner
        XCTAssertTrue(engine.canEdit(page, in: owner))
        var viewer = collection
        viewer.role = .viewer
        XCTAssertFalse(engine.canEdit(page, in: viewer))
        var own = page
        own.mode = .own
        XCTAssertFalse(engine.canEdit(own, in: owner), "own pages keep today's reader: no Edit")

        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        XCTAssertEqual(opening.base, SharedPageBase(version: 1, doc: page.doc), "the version and doc it opened")
        XCTAssertEqual(opening.memory.items, page.doc.memory.items)
        XCTAssertFalse(opening.memory.isDraft)
        XCTAssertFalse(opening.fromDraft)
    }

    func testAViewerGetsNoEditor() async throws {
        let engine = engine()
        await lisbonWithSintra(engine, role: .viewer)
        XCTAssertNil(engine.beginEdit(sintra, in: lisbon))
    }

    // MARK: While the editor is open

    func testTheEditorSaysTheWriterIsEditingUntilItClosesSavedOrNot() async throws {
        let engine = engine(sleep: { _ in try await Task.sleep(nanoseconds: 60_000_000_000) })
        await lisbonWithSintra(engine)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))

        engine.editorOpened(opening)
        await eventually { self.api.serverEditors(of: self.sintra, in: self.lisbon) == [self.me] }
        XCTAssertEqual(engine.watchPace?.interval, SharingEngine.readerInterval, "pulled every 10 s")
        XCTAssertEqual(engine.watchPace?.reason, .pageOnScreen)

        engine.editorClosed()
        await eventually { self.api.serverEditors(of: self.sintra, in: self.lisbon).isEmpty }
        XCTAssertNil(engine.watchPace, "nothing else on screen: no pulls")
        XCTAssertEqual(api.calls.filter { $0 == "PUT presence" }.count, 2, "true, then false")
    }

    func testSamsSaveMeanwhileIsSeenButNotTheWritersOwn() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        engine.editorOpened(opening)
        XCTAssertNil(engine.savedMeanwhile(opening))

        try samAdds("The sun came out")
        await engine.pull(.pageOnScreen)
        XCTAssertEqual(engine.savedMeanwhile(opening), sam, "Sam saved changes")
        XCTAssertEqual(opening.memory.items.count, 2, "the editor's page is not reloaded")

        _ = try await api.putPage(sintra, in: lisbon, save: PageSave(
            baseVersion: 2, mode: .together, doc: try XCTUnwrap(api.serverPage(sintra, in: lisbon)?.doc),
            snapshotAssetID: nil))
        await engine.pull(.pageOnScreen)
        XCTAssertEqual(stored(engine)?.version, 3)
        XCTAssertNil(engine.savedMeanwhile(opening), "the writer's own save never shows the banner")
        engine.editorClosed()
    }

    // MARK: Drafts

    func testAutosaveKeepsADraftHereThatEditOpensAgainAndUploadsNothing() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        var memory = opening.memory
        memory.items.append(line("Tiles everywhere", top: 400))
        memory.isDraft = true
        let calls = api.calls.count

        engine.keepDraft(memory, of: opening)
        await engine.drain()

        XCTAssertEqual(api.calls.count, calls, "nothing uploaded")
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(stored(engine)?.doc.memory.items.count, 2, "the others see nothing until Save")
        let reloaded = SharedStore(directory: folder).load()
        XCTAssertEqual(reloaded.drafts.map(\.memory), [memory], "kept across a relaunch")

        let again = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        XCTAssertTrue(again.fromDraft)
        XCTAssertEqual(again.memory, memory)
        XCTAssertEqual(again.base, opening.base, "on the version it first opened")

        try samAdds("The sun came out")
        await engine.pull(.refresh)
        let page = try XCTUnwrap(stored(engine))
        let copy = try copier.edit(again.memory, of: page, base: again.base.doc)
        engine.saveEdit(copy, of: again)
        XCTAssertNil(engine.draft(of: sintra), "Save takes the draft")
        await engine.drain()
        XCTAssertEqual(Set(words(api.serverPage(sintra, in: lisbon)?.doc)),
                       ["Sintra in the fog", "We got lost twice", "The sun came out", "Tiles everywhere"])
    }

    func testADraftOfAPageDeletedMeanwhileIsKeptForTheJournal() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        var memory = opening.memory
        memory.items.append(line("Tiles everywhere", top: 400))
        engine.keepDraft(memory, of: opening)

        api.serverDelete(page: sintra, in: lisbon)
        await engine.pull(.refresh)

        XCTAssertNil(stored(engine))
        XCTAssertNil(engine.draft(of: sintra))
        XCTAssertEqual(engine.rescues.map(\.memory), [memory])
        XCTAssertEqual(engine.rescues.first?.saved, false)
    }

    func testLeavingTakesTheDraftsWithoutKeepingThem() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        engine.keepDraft(opening.memory, of: opening)
        try engine.leave(lisbon)
        XCTAssertTrue(engine.library.drafts.isEmpty)
        XCTAssertTrue(engine.rescues.isEmpty, "what they added leaves with them (design.md 1.7)")
    }

    // MARK: Leaving

    func testLeavingCountsTheWritersPagesAndThePagesMadeTogetherTheyAddedToApart() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        try edit(engine, { $0.items.append(line("Tiles everywhere", top: 400)) })
        await engine.drain()
        let mine = SharedPageDoc(memory: Memory(title: "Alfama"))
        api.serverSave(page: SharedPageChange(id: UUID(), seq: 0, mode: .own, authorID: me, version: 1, doc: mine),
                       in: lisbon)
        let started = line("Belem", top: 60)
        api.serverSave(page: SharedPageChange(id: UUID(), seq: 0, mode: .together, authorID: me, version: 1,
                                              doc: SharedPageDoc(memory: Memory(title: "Belem", items: [started]),
                                                                 authors: [started.id.uuidString: sam])), in: lisbon)
        await engine.pull(.refresh)
        let collection = try XCTUnwrap(engine.library.collection(lisbon))

        XCTAssertEqual(collection.ownPageCount(of: me), 1, "Alfama; Belem, started here, is made together")
        XCTAssertEqual(collection.togetherPageCount(of: me), 1, "Sintra; nothing of the writer's is on Belem")
        XCTAssertEqual(collection.togetherPageCount(of: sam), 2)
        XCTAssertEqual(collection.ownPageCount(of: sam), 0)
    }

    // MARK: An own page gone on the server

    func testAnOwnPageDeletedOnTheServerIsNotMadeAgainAndTheJournalKeepsItsOriginal() async throws {
        let engine = engine()
        api.serverCreate(lisbon, title: "Lisbon", owner: ann, members: [ann: .owner, me: .editor])
        await engine.pull(.joined)
        let photo = try images.save(SharedImageFixtures.png(alpha: false), id: UUID())
        let original = Memory(title: "Tram 28", savedAt: clock, items: [
            CanvasItem(content: .image(ImageRef(displayName: "tram", fileName: photo)), position: .zero)
        ])
        let first = try copier.copy(original, now: clock)
        engine.add(first, of: original, to: lisbon)
        await engine.drain()
        XCTAssertEqual(api.serverPage(first.page.id, in: lisbon)?.version, 1)

        var changed = original
        changed.title = "Tram 28, again"
        changed.savedAt = clock + 60
        let shared = try XCTUnwrap(engine.copyPage(try XCTUnwrap(engine.copies(of: original.id).first)))
        engine.add(try copier.copy(changed, replacing: shared, now: clock), of: changed, to: lisbon)
        api.serverDelete(page: first.page.id, in: lisbon)
        await engine.drain()

        XCTAssertNil(api.serverPage(first.page.id, in: lisbon), "a page the owner deleted does not come back")
        XCTAssertNil(engine.library.collection(lisbon)?.pages.first { $0.id == first.page.id })
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(engine.copies(of: original.id), [], "the chip goes")
        XCTAssertTrue(images.exists(fileName: photo), "the journal's original is untouched")
        XCTAssertTrue(engine.rescues.isEmpty, "an own page's original is in the journal already")
    }

    // MARK: Copies made together

    func testMakeTogetherCopiesWithTheAIFieldsAndEveryElementTheWriters() throws {
        let photo = try images.save(SharedImageFixtures.jpegWithEveryMetadataBlock(), id: UUID())
        let sticker = try images.save(SharedImageFixtures.png(alpha: true), id: UUID())
        let backdrop = try images.save(SharedImageFixtures.png(alpha: false), id: UUID())
        let original = Memory(title: "Tram 28", savedAt: clock, items: [
            CanvasItem(content: .image(ImageRef(displayName: "tram", fileName: photo, summary: "a yellow tram")),
                       position: .zero),
            CanvasItem(content: .sticker(GeneratedSticker(prompt: "a bell", symbolName: "bell", fileName: sticker)),
                       position: .zero)
        ], backgroundFileName: backdrop, backgroundSummary: "dusk over the river", isDraft: false)

        let copy = try copier.copy(original, mode: .together, now: clock)

        XCTAssertEqual(copy.page.mode, .together)
        XCTAssertNotEqual(copy.page.id, original.id)
        let memory = copy.page.doc.memory
        XCTAssertEqual(memory.backgroundSummary, "dusk over the river", "Mira's words stay (Q11)")
        guard case .image(let ref) = memory.items[0].content, case .sticker(let made) = memory.items[1].content else {
            return XCTFail("kinds")
        }
        XCTAssertEqual(ref.summary, "a yellow tram")
        XCTAssertEqual(made.prompt, "a bell")
        XCTAssertNotEqual(ref.fileName, photo, "new file ids")
        let bytes = try Data(contentsOf: media.appendingPathComponent(ref.fileName))
        XCTAssertNil(SharedImageFixtures.properties(bytes)?[kCGImagePropertyGPSDictionary], "no GPS")
        XCTAssertEqual(Set(copy.page.doc.authors.values), [me])
        XCTAssertFalse(memory.isDraft)
        XCTAssertNil(memory.savedAt, "local-only fields dropped")
        XCTAssertEqual(copy.newFiles.count, 3)
    }

    func testAnEditKeepsIdsAndTheFilesItHadAndCopiesOnlyTheNewOnes() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let old = UUID()
        try SharedStore(directory: folder).saveMedia(SharedImageFixtures.png(alpha: false), fileName: "\(old).png")
        api.serverStore(asset: old, data: SharedImageFixtures.png(alpha: false))
        try api.serverEdit(page: sintra, in: lisbon, by: sam) {
            $0.items.append(CanvasItem(content: .image(ImageRef(displayName: "hill", fileName: "\(old).png",
                                                               summary: "a green hill")), position: .zero))
        }
        await engine.pull(.refresh)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        let fresh = try images.save(SharedImageFixtures.jpegWithEveryMetadataBlock(), id: UUID())
        var memory = opening.memory
        memory.items.append(CanvasItem(content: .image(ImageRef(displayName: "tiles", fileName: fresh,
                                                               summary: "blue tiles")), position: .zero))

        let copy = try copier.edit(memory, of: try XCTUnwrap(stored(engine)), base: opening.base.doc)

        XCTAssertEqual(copy.page.id, sintra)
        XCTAssertEqual(copy.page.doc.memory.items.map(\.id), memory.items.map(\.id), "the merge matches ids")
        XCTAssertEqual(copy.page.doc.memory.createdAt, opening.base.doc.memory.createdAt)
        XCTAssertTrue(copy.page.doc.memory.imageFileNames.contains("\(old).png"), "a file it had keeps its name")
        XCTAssertEqual(copy.newFiles.count, 1, "only the editor's new photo goes up")
        let added = try XCTUnwrap(copy.newFiles.first)
        XCTAssertTrue(copy.page.doc.memory.imageFileNames.contains(added.fileName))
        let bytes = try Data(contentsOf: media.appendingPathComponent(added.fileName))
        XCTAssertNil(SharedImageFixtures.properties(bytes)?[kCGImagePropertyGPSDictionary],
                     "drawn again without metadata")
        XCTAssertEqual(copy.page.doc.authors[memory.items.last!.id.uuidString], me, "a new element is the writer's")
        XCTAssertEqual(copy.page.doc.authors[memory.items[0].id.uuidString], ann, "an element keeps its author")
        let summaries = copy.page.doc.memory.items.compactMap { item -> String? in
            if case .image(let ref) = item.content { return ref.summary }
            return nil
        }
        XCTAssertEqual(Set(summaries), ["a green hill", "blue tiles"])
    }
}
