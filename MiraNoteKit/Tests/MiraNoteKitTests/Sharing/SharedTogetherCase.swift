import XCTest
@testable import MiraNoteKit

/// ios #340 part 3's fixture: Ann's "Lisbon", with Sam and the writer
/// (`me`) as editors, and "Sintra", a page Ann and Sam made together (a
/// line each, v1), pulled here. The writer's editor saves through
/// `SharedPageCopier.edit`; Sam saves on his phone through route 13
/// (`serverEdit`).
@MainActor
class SharedTogetherCase: XCTestCase {
    let me = "00000000-0000-4000-8000-000000000001"
    let ann = "00000000-0000-4000-8000-0000000000a1"
    let sam = "00000000-0000-4000-8000-0000000000b2"
    let lisbon = UUID()
    let sintra = UUID()
    var root: URL!
    var api: FakeSharingAPI!
    var images: ImageFileStore!
    var sounds: SoundFileStore!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    /// The pictures `snapshots` drew.
    var drawn: [Memory] = []

    var folder: URL { root.appendingPathComponent("Shared", isDirectory: true) }
    var media: URL { folder.appendingPathComponent("media", isDirectory: true) }
    var copier: SharedPageCopier { SharedPageCopier(images: images, sounds: sounds, media: media, me: me) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("together-\(UUID().uuidString)")
        images = ImageFileStore(directory: root.appendingPathComponent("MiraNoteImages"), sharedMedia: media)
        sounds = SoundFileStore(directory: root.appendingPathComponent("MiraNoteSounds"), sharedMedia: media)
        api = FakeSharingAPI(me: me)
        drawn = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func engine(sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in }) -> SharingEngine {
        let engine = SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { [unowned self] in me },
                                   now: { [unowned self] in clock }, sleep: sleep, runsOnItsOwn: false)
        engine.snapshots = { [unowned self] memory in
            drawn.append(memory)
            return SharedImageFixtures.jpegWithEveryMetadataBlock()
        }
        return engine
    }

    func line(_ words: String, top: CGFloat) -> CanvasItem {
        CanvasItem(content: .text(TextBlock(text: words, pointSize: 20)), position: CGPoint(x: 180, y: top),
                   size: CGSize(width: 260, height: 50))
    }

    /// Lisbon and Sintra on the server, pulled here.
    func lisbonWithSintra(_ engine: SharingEngine, role: SharedRole = .editor) async {
        api.serverSetName("Ann Lee", for: ann)
        api.serverSetName("Sam Park", for: sam)
        api.serverCreate(lisbon, title: "Lisbon", owner: ann, members: [ann: .owner, sam: .editor, me: role])
        let fog = line("Sintra in the fog", top: 60), lost = line("We got lost twice", top: 140)
        let doc = SharedPageDoc(memory: Memory(id: sintra, title: "Sintra in the fog", items: [fog, lost]),
                                authors: [fog.id.uuidString: ann, lost.id.uuidString: sam])
        api.serverSave(page: SharedPageChange(id: sintra, seq: 0, mode: .together, authorID: ann, version: 1,
                                              doc: doc, updatedBy: sam), in: lisbon)
        await engine.pull(.joined)
    }

    func stored(_ engine: SharingEngine) -> SharedPage? {
        engine.library.collection(lisbon)?.pages.first { $0.id == sintra }
    }

    /// Sam, on his phone, adds a line to Sintra as the server has it.
    @discardableResult
    func samAdds(_ words: String, top: CGFloat = 300) throws -> CanvasItem {
        let added = line(words, top: top)
        try api.serverEdit(page: sintra, in: lisbon, by: sam) { $0.items.append(added) }
        return added
    }

    /// The writer edits Sintra: Edit, `change`, then Save as the app does
    /// (the copier, then the engine). Returns what the editor opened.
    @discardableResult
    func edit(_ engine: SharingEngine, _ change: (inout Memory) -> Void,
              beforeSave: () throws -> Void = {}) throws -> SharedEditOpening {
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        engine.editorOpened(opening)
        var memory = opening.memory
        change(&memory)
        try beforeSave()
        let page = try XCTUnwrap(stored(engine))
        let copy = try copier.edit(memory, of: page, base: opening.base.doc)
        XCTAssertTrue(engine.saveEdit(copy, of: opening))
        engine.editorClosed()
        return opening
    }

    func words(_ doc: SharedPageDoc?) -> [String] {
        (doc?.memory.items ?? []).compactMap {
            if case .text(let block) = $0.content { return block.text }
            return nil
        }
    }

    func author(of words: String, in doc: SharedPageDoc?) -> String? {
        guard let doc, let item = doc.memory.items.first(where: {
            if case .text(let block) = $0.content { return block.text == words }
            return false
        }) else { return nil }
        return doc.authors[item.id.uuidString]
    }

    func putPages() -> Int { api.calls.filter { $0 == "PUT page" }.count }
}
