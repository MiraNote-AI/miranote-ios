import XCTest
@testable import MiraNoteKit

/// ios #372: a page made together whose first save's reply was lost is
/// sent again. The server has it already (409), and the merge starts from
/// the doc that was first sent, so what another member changed since stays.
final class SharedTogetherResendTests: SharedTogetherCase {
    private let clay = "#B4826D"
    private let sage = "#D6E3D4"

    /// A page the writer starts in Lisbon, made together, queued here.
    private func addPorto(_ engine: SharingEngine) throws -> UUID {
        let memory = Memory(title: "Porto", items: [line("Porto by the river", top: 60), line("Port wine", top: 140)],
                            pageColorName: clay)
        let copy = try copier.copy(memory, replacing: nil, mode: .together)
        XCTAssertTrue(engine.add(copy, of: nil, to: lisbon))
        return copy.page.id
    }

    private func page(_ id: UUID, _ engine: SharingEngine) throws -> SharedPage {
        try XCTUnwrap(engine.library.collection(lisbon)?.pages.first { $0.id == id })
    }

    /// The first save reaches the server; its reply does not come back.
    private func sendLosingTheReply(_ id: UUID, _ engine: SharingEngine) async throws {
        let sent = try page(id, engine)
        api.failures["PUT page"] = [.network(.timedOut)]
        await engine.drain()
        try api.serverPut(page: id, in: lisbon, save: PageSave(
            baseVersion: 0, mode: .together, doc: sent.doc, snapshotAssetID: sent.snapshotAssetID), by: me)
        XCTAssertEqual(try page(id, engine).version, 0, "this phone does not know it is up")
    }

    private func retry(_ engine: SharingEngine, after attempts: Int = 1) async {
        clock.addTimeInterval(SharingEngine.backoff(attempts: attempts) + 1)
        await engine.drain()
    }

    /// The writer edits the page and saves, as `edit(_:_:)` does Sintra.
    private func change(_ id: UUID, _ engine: SharingEngine, _ edit: (inout Memory) -> Void) throws {
        save(try XCTUnwrap(engine.beginEdit(id, in: lisbon)), engine, edit)
    }

    private func save(_ opening: SharedEditOpening, _ engine: SharingEngine, _ edit: (inout Memory) -> Void) {
        var memory = opening.memory
        edit(&memory)
        do {
            let copy = try copier.edit(memory, of: try page(opening.pageID, engine), base: opening.base.doc)
            XCTAssertTrue(engine.saveEdit(copy, of: opening))
        } catch {
            XCTFail("\(error)")
        }
    }

    /// The page's words in any order: equal `zIndex` merges by random id.
    private func wordSet(_ doc: SharedPageDoc?) -> Set<String> {
        Set(words(doc))
    }

    private func setWords(_ words: String, at index: Int, in memory: inout Memory) {
        guard case .text(var block) = memory.items[index].content else { return XCTFail("not a text") }
        block.text = words
        memory.items[index].content = .text(block)
    }

    func testAResentNewPageKeepsWhatAnotherMemberChangedSince() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let porto = try addPorto(engine)
        try await sendLosingTheReply(porto, engine)
        try api.serverEdit(page: porto, in: lisbon, by: sam) {
            $0.pageColorName = sage
            setWords("Port wine at six", at: 1, in: &$0)
        }

        await retry(engine)

        let server = try XCTUnwrap(api.serverPage(porto, in: lisbon))
        XCTAssertEqual(server.doc?.memory.pageColorName, sage, "Sam's color stays")
        XCTAssertEqual(wordSet(server.doc), ["Porto by the river", "Port wine at six"], "and Sam's words")
        XCTAssertTrue(engine.library.outbox.isEmpty, "the save is over")
        let mine = try page(porto, engine)
        XCTAssertEqual(mine.doc, server.doc, "this phone has Sam's changes")
        XCTAssertEqual(mine.version, server.version)
        XCTAssertEqual(mine.status, .synced)
        XCTAssertNil(mine.pendingBase)
        XCTAssertEqual(engine.takeMergeNotice(for: porto)?.savers, [sam])
    }

    func testAResentNewPageNobodyElseChangedGoesUp() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let porto = try addPorto(engine)
        let doc = try page(porto, engine).doc
        try await sendLosingTheReply(porto, engine)
        await retry(engine)
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(wordSet(api.serverPage(porto, in: lisbon)?.doc), wordSet(doc))
        XCTAssertEqual(try page(porto, engine).status, .synced)
        XCTAssertNil(engine.takeMergeNotice(for: porto), "no toast without someone else's save")
    }

    func testAnEditMadeBeforeTheResendIsKeptBesideAnotherMembers() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let porto = try addPorto(engine)
        try await sendLosingTheReply(porto, engine)
        try api.serverEdit(page: porto, in: lisbon, by: sam) { $0.pageColorName = sage }
        try change(porto, engine) { setWords("Porto at dusk", at: 0, in: &$0) }

        await retry(engine)

        let doc = api.serverPage(porto, in: lisbon)?.doc
        XCTAssertEqual(doc?.memory.pageColorName, sage, "Sam's color stays")
        XCTAssertEqual(wordSet(doc), ["Porto at dusk", "Port wine"], "and the writer's words")
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    /// A page an older build left waiting: up, in conflict, edited since,
    /// and with no note of what was first sent.
    func testANewPageAnOlderBuildLeftInConflictKeepsBothSides() async throws {
        let old = engine()
        await lisbonWithSintra(old)
        let porto = try addPorto(old)
        let sent = try page(porto, old)
        try api.serverPut(page: porto, in: lisbon, save: PageSave(
            baseVersion: 0, mode: .together, doc: sent.doc, snapshotAssetID: sent.snapshotAssetID), by: me)
        try api.serverEdit(page: porto, in: lisbon, by: sam) { $0.pageColorName = sage }
        try change(porto, old) { setWords("Porto at dusk", at: 0, in: &$0) }
        let store = SharedStore(directory: folder)
        var library = store.load()
        for index in library.outbox.indices { library.outbox[index].conflicted = true }
        store.save(library)

        let engine = engine()
        await engine.drain()

        let doc = api.serverPage(porto, in: lisbon)?.doc
        XCTAssertEqual(doc?.memory.pageColorName, sage)
        XCTAssertEqual(wordSet(doc), ["Porto at dusk", "Port wine"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    /// The app updated: the store as the older build left it, with no
    /// note of what was first sent, read by this one.
    private func updated(from old: SharingEngine, _ change: (inout SharedLibrary) -> Void = { _ in }) -> SharingEngine {
        let store = SharedStore(directory: folder)
        var library = old.library
        for index in library.collections.indices {
            for page in library.collections[index].pages.indices {
                library.collections[index].pages[page].firstSent = nil
            }
        }
        change(&library)
        store.save(library)
        return engine()
    }

    /// The older build's first save lost its reply, and the writer edited
    /// the page before the update.
    func testAnEditMadeBeforeAnUpdateIsKept() async throws {
        let old = engine()
        await lisbonWithSintra(old)
        let porto = try addPorto(old)
        try await sendLosingTheReply(porto, old)
        try api.serverEdit(page: porto, in: lisbon, by: sam) { $0.pageColorName = sage }
        try change(porto, old) { setWords("Porto at dusk", at: 0, in: &$0) }

        let engine = updated(from: old)
        await retry(engine)

        let doc = api.serverPage(porto, in: lisbon)?.doc
        XCTAssertEqual(wordSet(doc), ["Porto at dusk", "Port wine"], "the writer's words")
        XCTAssertEqual(doc?.memory.pageColorName, sage, "beside Sam's color")
        XCTAssertEqual(try page(porto, engine).doc, doc)
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    /// The same, with this build's first try offline.
    func testAnEditMadeBeforeAnUpdateIsKeptAfterATryOffline() async throws {
        let old = engine()
        await lisbonWithSintra(old)
        let porto = try addPorto(old)
        try await sendLosingTheReply(porto, old)
        try change(porto, old) { setWords("Porto at dusk", at: 0, in: &$0) }

        let engine = updated(from: old)
        api.failures["PUT page"] = [.network(.offline)]
        await retry(engine)
        await retry(engine, after: 2)

        XCTAssertEqual(wordSet(api.serverPage(porto, in: lisbon)?.doc), ["Porto at dusk", "Port wine"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    /// The same, with the older build stopped before it counted its try.
    func testAnEditMadeBeforeAnUpdateIsKeptWhenTheTryWasNotCounted() async throws {
        let old = engine()
        await lisbonWithSintra(old)
        let porto = try addPorto(old)
        try await sendLosingTheReply(porto, old)
        try change(porto, old) { setWords("Porto at dusk", at: 0, in: &$0) }

        let engine = updated(from: old) {
            for index in $0.outbox.indices { $0.outbox[index].attempts = 0 }
        }
        await retry(engine)

        XCTAssertEqual(wordSet(api.serverPage(porto, in: lisbon)?.doc), ["Porto at dusk", "Port wine"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    /// The doc first sent outlives a relaunch. The page was edited before
    /// it went, so no other doc kept here is what the server first had.
    func testAResendAfterARelaunchMergesFromTheDocFirstSent() async throws {
        let before = engine()
        await lisbonWithSintra(before)
        let porto = try addPorto(before)
        try change(porto, before) { setWords("Porto at dusk", at: 0, in: &$0) }
        try await sendLosingTheReply(porto, before)
        try api.serverEdit(page: porto, in: lisbon, by: sam) { setWords("Porto at dawn", at: 0, in: &$0) }

        let engine = engine()
        await retry(engine)

        XCTAssertEqual(wordSet(api.serverPage(porto, in: lisbon)?.doc), ["Porto at dawn", "Port wine"],
                       "Sam's words stay: the writer has not changed them since")
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    /// Edit opened on the new page before its first save was up.
    func testAnEditOpenedBeforeTheFirstSaveWasUpGoesUp() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let porto = try addPorto(engine)
        let opening = try XCTUnwrap(engine.beginEdit(porto, in: lisbon))
        await engine.drain()
        XCTAssertEqual(try page(porto, engine).version, 1)
        try api.serverEdit(page: porto, in: lisbon, by: sam) { $0.pageColorName = sage }

        save(opening, engine) { setWords("Porto at dusk", at: 0, in: &$0) }
        await engine.drain()

        let doc = api.serverPage(porto, in: lisbon)?.doc
        XCTAssertEqual(doc?.memory.pageColorName, sage)
        XCTAssertEqual(wordSet(doc), ["Porto at dusk", "Port wine"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(try page(porto, engine).status, .synced)
    }

    /// An edit saved while the save before it is on its way starts from
    /// what that save sent.
    func testAnEditSavedDuringASaveKeepsWhatAnotherMemberChangedSince() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let porto = try addPorto(engine)
        var puts = 0
        api.gate = { [unowned self] route in
            guard route == "PUT page" else { return }
            puts += 1
            if puts == 1 { try? change(porto, engine) { setWords("Porto at dusk", at: 0, in: &$0) } }
            if puts == 2 { _ = try? api.serverEdit(page: porto, in: lisbon, by: sam) { $0.pageColorName = sage } }
        }

        await engine.drain()

        let doc = api.serverPage(porto, in: lisbon)?.doc
        XCTAssertEqual(doc?.memory.pageColorName, sage, "Sam's color stays")
        XCTAssertEqual(wordSet(doc), ["Porto at dusk", "Port wine"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertNil(try page(porto, engine).pendingBase)
    }

    /// The same for a page the server had already.
    func testAnEditSavedDuringAnEditsSaveKeepsWhatAnotherMemberChangedSince() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        try edit(engine, { setWords("Sintra at noon", at: 0, in: &$0) })
        var puts = 0
        api.gate = { [unowned self] route in
            guard route == "PUT page" else { return }
            puts += 1
            if puts == 1 { _ = try? edit(engine, { setWords("Sintra at dusk", at: 0, in: &$0) }) }
            if puts == 2 {
                _ = try? api.serverEdit(page: sintra, in: lisbon, by: sam) { setWords("Lost thrice", at: 1, in: &$0) }
            }
        }

        await engine.drain()

        XCTAssertEqual(wordSet(api.serverPage(sintra, in: lisbon)?.doc), ["Sintra at dusk", "Lost thrice"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertNil(stored(engine)?.pendingBase)
    }
}
