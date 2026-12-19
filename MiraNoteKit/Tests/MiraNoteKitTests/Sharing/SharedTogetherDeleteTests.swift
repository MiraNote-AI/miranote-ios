import XCTest
@testable import MiraNoteKit

/// ios #345 (design.md 1.7, api route 15): a page made together is
/// deleted for everyone by its creator while they may edit their own
/// pages (owner or editor), or by the owner, any page; own pages keep
/// their rule. It leaves the other phones at their next pull, and an
/// editor open on it elsewhere keeps its edit for the journal (ios #340).
final class SharedTogetherDeleteTests: SharedTogetherCase {
    /// Lisbon, owned by `owner`, with "Sintra" made together: started by
    /// `creator`, with a line each by its creator, Ann and Sam; the
    /// writer is in it as `role`. Pulled here.
    func lisbon(_ engine: SharingEngine, sintraBy creator: String, owner: String,
                role: SharedRole) async throws -> SharedCollection {
        api.serverSetName("Ann Lee", for: ann)
        api.serverSetName("Sam Park", for: sam)
        var members: [String: SharedRole] = [ann: .editor, sam: .editor, me: role]
        members[owner] = .owner
        api.serverCreate(lisbon, title: "Lisbon", owner: owner, members: members)
        let first = line("Sintra in the fog", top: 60), annLine = line("Tiles on every wall", top: 140)
        let samLine = line("We got lost twice", top: 220)
        let doc = SharedPageDoc(memory: Memory(id: sintra, title: "Sintra", items: [first, annLine, samLine]),
                                authors: [first.id.uuidString: creator, annLine.id.uuidString: ann,
                                          samLine.id.uuidString: sam])
        api.serverSave(page: SharedPageChange(id: sintra, seq: 0, mode: .together, authorID: creator, version: 1,
                                              doc: doc), in: lisbon)
        await engine.pull(.joined)
        return try XCTUnwrap(engine.library.collection(lisbon))
    }

    /// The reason the fake's route 15 refuses the writer's delete of
    /// Sintra with; nil when it deletes it.
    func serverRefusal() async -> SharingReason? {
        do {
            try await api.deletePage(sintra, in: lisbon)
            return nil
        } catch {
            return reason(error)
        }
    }

    func reason(_ error: Error?) -> SharingReason? {
        if case .refused(_, let reason, _)? = error as? SharingError { return reason }
        return nil
    }

    /// A member's phone: its own store, signed in as `userID`.
    func phone(of userID: String) -> SharingEngine {
        SharingEngine(store: SharedStore(directory: root.appendingPathComponent("Shared-\(userID)")), api: api,
                      accountID: { userID }, now: { [unowned self] in clock }, sleep: { _ in }, runsOnItsOwn: false)
    }

    /// `userID`'s phone pulls, as them.
    func pull(_ phone: SharingEngine, as userID: String, _ reason: SharingEngine.PullReason) async {
        let caller = api.me
        api.me = userID
        defer { api.me = caller }
        await phone.pull(reason)
    }

    // MARK: Who may delete

    /// One row of route 15's table: the page's author or creator, the
    /// writer's role, and whether the writer may delete it.
    struct Row {
        let author: String
        let role: SharedRole
        let may: Bool
        let who: String
    }

    func testWhoMayDeleteFollowsRoute15ForBothModes() async throws {
        let engine = engine()
        let collection = try await lisbon(engine, sintraBy: me, owner: ann, role: .editor)
        let page = try XCTUnwrap(stored(engine))
        let table = [
            Row(author: me, role: .editor, may: true, who: "its author or creator, an editor"),
            Row(author: me, role: .owner, may: true, who: "its author or creator, the owner"),
            Row(author: me, role: .viewer, may: false, who: "its author or creator, now a viewer"),
            Row(author: sam, role: .editor, may: false, who: "another editor"),
            Row(author: sam, role: .viewer, may: false, who: "a viewer"),
            Row(author: sam, role: .owner, may: true, who: "the owner, any page")
        ]
        for mode in [SharedPageMode.together, .own] {
            for row in table {
                var shown = page
                shown.mode = mode
                shown.author = row.author
                var held = collection
                held.role = row.role
                XCTAssertEqual(engine.canDelete(shown, in: held), row.may, "\(mode): \(row.who)")
            }
        }
    }

    func testItsCreatorAsAnEditorDeletesItForEveryone() async throws {
        let engine = engine()
        let collection = try await lisbon(engine, sintraBy: me, owner: ann, role: .editor)
        XCTAssertTrue(engine.canDelete(try XCTUnwrap(stored(engine)), in: collection))

        try engine.deletePage(sintra, in: lisbon)

        XCTAssertNil(stored(engine), "it leaves this phone at once")
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.deletePage(pageID: sintra)])
        await engine.drain()
        XCTAssertNil(api.serverPage(sintra, in: lisbon), "route 15 lets its creator delete it")
        XCTAssertTrue(engine.library.outbox.isEmpty, "nothing refused")
        await engine.pull(.refresh)
        XCTAssertNil(stored(engine), "not brought back")
    }

    func testItsCreatorAsAViewerCannot() async throws {
        let engine = engine()
        let collection = try await lisbon(engine, sintraBy: me, owner: ann, role: .viewer)
        XCTAssertFalse(engine.canDelete(try XCTUnwrap(stored(engine)), in: collection))

        XCTAssertEqual(reason(XCTAssertThrowsAndReturn { try engine.deletePage(sintra, in: lisbon) }),
                       .forbiddenRole)
        XCTAssertNotNil(stored(engine))
        XCTAssertTrue(engine.library.outbox.isEmpty)
        let refused = await serverRefusal()
        XCTAssertEqual(refused, .forbiddenRole, "route 15 refuses a viewer")
        XCTAssertNotNil(api.serverPage(sintra, in: lisbon))
    }

    func testAnotherEditorCannotEvenWhereTheyAddedToIt() async throws {
        let engine = engine()
        _ = try await lisbon(engine, sintraBy: sam, owner: ann, role: .editor)
        try api.serverEdit(page: sintra, in: lisbon, by: me) { $0.items.append(self.line("Mine", top: 300)) }
        await engine.pull(.refresh)
        let collection = try XCTUnwrap(engine.library.collection(lisbon))
        XCTAssertFalse(engine.canDelete(try XCTUnwrap(stored(engine)), in: collection), "Sam started it")

        XCTAssertEqual(reason(XCTAssertThrowsAndReturn { try engine.deletePage(sintra, in: lisbon) }),
                       .forbiddenRole)
        let refused = await serverRefusal()
        XCTAssertEqual(refused, .forbiddenRole, "route 15 refuses them too")
        XCTAssertNotNil(api.serverPage(sintra, in: lisbon))
    }

    func testTheOwnerDeletesOneSomeoneElseStarted() async throws {
        let engine = engine()
        let collection = try await lisbon(engine, sintraBy: ann, owner: me, role: .owner)
        XCTAssertTrue(engine.canDelete(try XCTUnwrap(stored(engine)), in: collection))

        try engine.deletePage(sintra, in: lisbon)
        await engine.drain()

        XCTAssertNil(api.serverPage(sintra, in: lisbon))
        XCTAssertTrue(engine.library.outbox.isEmpty, "nothing refused")
    }

    // MARK: Afterwards

    func testItLeavesTheOtherPhonesAtTheirNextPull() async throws {
        let engine = engine()
        _ = try await lisbon(engine, sintraBy: me, owner: ann, role: .editor)
        let sams = phone(of: sam)
        await pull(sams, as: sam, .joined)
        XCTAssertNotNil(sams.library.collection(lisbon)?.pages.first { $0.id == sintra })

        try engine.deletePage(sintra, in: lisbon)
        await engine.drain()
        await pull(sams, as: sam, .refresh)

        XCTAssertNotNil(sams.library.collection(lisbon), "Sam is still in Lisbon")
        XCTAssertNil(sams.library.collection(lisbon)?.pages.first { $0.id == sintra }, "Sintra left his phone")
    }

    func testAnEditorOpenOnItElsewhereKeepsTheEditForTheJournal() async throws {
        let engine = engine()
        _ = try await lisbon(engine, sintraBy: sam, owner: ann, role: .editor)
        let opening = try XCTUnwrap(engine.beginEdit(sintra, in: lisbon))
        engine.editorOpened(opening)
        // Sam, its creator and an editor, deletes it on his phone meanwhile.
        api.me = sam
        try await api.deletePage(sintra, in: lisbon)
        api.me = me
        var memory = opening.memory
        memory.items.append(line("Tiles everywhere", top: 400))
        let copy = try copier.edit(memory, of: try XCTUnwrap(stored(engine)), base: opening.base.doc)
        engine.saveEdit(copy, of: opening)
        engine.editorClosed()

        await engine.drain()

        XCTAssertNil(api.serverPage(sintra, in: lisbon), "not made again")
        XCTAssertNil(stored(engine), "it leaves this phone")
        let rescue = try XCTUnwrap(engine.rescues.first, "the edit is kept for Daily Log")
        XCTAssertEqual(rescue.pageTitle, "Sintra")
        XCTAssertTrue(words(SharedPageDoc(memory: rescue.memory)).contains("Tiles everywhere"))
    }
}
