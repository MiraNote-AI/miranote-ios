import XCTest
@testable import MiraNoteKit

/// Ann's "Lisbon" with Sam, a page made together, and the helpers the
/// presence tests share.
class SharedPresenceCase: SharingSyncCase {
    let sam = "00000000-0000-4000-8000-0000000000b2"

    /// Ann's "Lisbon" with Sam and the caller as editors, and "Sintra",
    /// a page Ann and Sam made together, pulled here.
    func lisbonWithSintra(_ engine: SharingEngine) async -> (collection: UUID, sintra: UUID) {
        let collection = UUID()
        api.serverCreate(collection, title: "Lisbon", owner: ann, members: [ann: .owner, sam: .editor, me: .editor])
        let sintra = together("Sintra", in: collection)
        await engine.pull(.joined)
        return (collection, sintra)
    }

    @discardableResult
    func together(_ title: String, in collection: UUID, id: UUID = UUID(), version: Int = 1) -> UUID {
        api.serverSave(page: SharedPageChange(id: id, seq: 0, mode: .together, authorID: ann, version: version,
                                              doc: SharedPageDoc(memory: Memory(title: title))), in: collection)
        return id
    }

    @discardableResult
    func own(_ title: String, by author: String, in collection: UUID) -> UUID {
        let id = UUID()
        api.serverSave(page: SharedPageChange(id: id, seq: 0, mode: .own, authorID: author, version: 1,
                                              doc: SharedPageDoc(memory: Memory(title: title))), in: collection)
        return id
    }

    /// Lets the main actor's other tasks run until `condition` holds, for
    /// at most 2 s; the test fails if it never does.
    func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let met = await eventually(timeout: .seconds(2), condition)
        XCTAssertTrue(met, "never happened", file: file, line: line)
    }

    func assertRefused(_ status: Int, _ reason: SharingReason, file: StaticString = #filePath,
                       line: UInt = #line, _ call: () async throws -> Void) async {
        do {
            try await call()
            XCTFail("not refused", file: file, line: line)
        } catch {
            XCTAssertEqual(SharingError(error), .refused(status: status, reason: reason, detail: nil),
                           file: file, line: line)
        }
    }
}

/// ios #340 (IOS-6) part 2: "Sam is adding to this page" (design.md 2.3
/// and 5.3). The engine reads each sync's `editing` rows and keeps them in
/// memory, leaving out the writer, anyone they blocked, ended rows and own
/// pages; the fake server keeps route 16's rows and rights.
final class SharedPresenceTests: SharedPresenceCase {
    // MARK: Reading presence

    func testASyncSaysWhoIsAddingToAPageMadeTogether() async {
        api.now = { [unowned self] in clock }
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [], "nobody yet")

        api.serverSetEditing(sam, page: sintra, in: lisbon)
        api.serverSetEditing(ann, page: sintra, in: lisbon)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [ann, sam].sorted(), "the server's order")
        XCTAssertEqual(engine.editing[lisbon]?.count, 2)

        api.serverStopEditing(sam, page: sintra, in: lisbon)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [ann], "each pull replaces the rows")
        api.serverStopEditing(ann, page: sintra, in: lisbon)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [])
        XCTAssertNil(engine.editing[lisbon], "nothing kept for a collection without rows")
    }

    func testTheWriterAndAnyoneTheyBlockedAreLeftOut() async throws {
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        try await api.setPresence(editing: true, page: sintra, in: lisbon)
        api.serverSetEditing(sam, page: sintra, in: lisbon)
        try await api.block(sam)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.blockedUserIDs, [sam])
        XCTAssertEqual(engine.editing[lisbon]?.map(\.userID).sorted(), [me, sam].sorted(), "both rows came")
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [], "neither the writer nor Sam, blocked, shows")

        try await api.unblock(sam)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [sam])
    }

    /// User ids are uuids: the server writes them in lower case, and the
    /// writer's or a blocked id in another case is still the same person.
    func testUserIdsAreComparedInEitherCase() async throws {
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        try await api.block(sam)
        await engine.pull(.refresh)
        let until = clock.addingTimeInterval(45)
        engine.applyEditing(SyncAnswer(collections: [
            SyncCollection(id: lisbon, title: "Lisbon", ownerID: ann, role: .editor, seq: 1, editing: [
                SharedEditing(pageID: sintra, userID: me.uppercased(), until: until),
                SharedEditing(pageID: sintra, userID: sam.uppercased(), until: until),
                SharedEditing(pageID: sintra, userID: ann.uppercased(), until: until),
                SharedEditing(pageID: sintra, userID: ann, until: until)
            ])
        ]))
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [ann.uppercased()],
                       "Ann once; not the writer, not Sam")
    }

    func testAnOwnPageNeverSaysSomeoneIsAdding() async {
        let engine = engine()
        let (lisbon, _) = await lisbonWithSintra(engine)
        let pasteis = own("Pasteis", by: sam, in: lisbon)
        api.serverSetEditing(sam, page: pasteis, in: lisbon)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.editing[lisbon]?.map(\.pageID), [pasteis], "the server lets Sam edit his own page")
        XCTAssertEqual(engine.editors(of: pasteis, in: lisbon), [], "an own page never says so")
    }

    func testARowEndsWhenItsUntilPassesOnThePhonesClock() async {
        api.now = { [unowned self] in clock }
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        api.serverSetEditing(sam, page: sintra, in: lisbon)
        await engine.pull(.refresh)
        clock.addTimeInterval(44)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [sam])
        clock.addTimeInterval(2)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [], "45 s after Sam's last beat")

        // Offline, the next pull fails, and the ended row still goes, so a
        // screen showing it redraws.
        XCTAssertNotNil(engine.editing[lisbon])
        api.failures["POST sync"] = [.network(.offline)]
        await engine.pull(.refresh)
        XCTAssertNil(engine.editing[lisbon])
    }

    func testAServerClockAheadOrBehindStillGivesARow45Seconds() async {
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        for offset in [-3600.0, 3600] {
            api.now = { [unowned self] in clock.addingTimeInterval(offset) }
            api.serverSetEditing(sam, page: sintra, in: lisbon)
            await engine.pull(.refresh)
            XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [sam], "server clock off by \(offset) s")
            clock.addTimeInterval(46)
            XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [], "server clock off by \(offset) s")
        }
    }

    func testPresenceIsNotKeptOnThisPhone() async {
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        api.serverSetEditing(sam, page: sintra, in: lisbon)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [sam])
        let relaunched = self.engine()
        XCTAssertNotNil(relaunched.library.collection(lisbon), "the library was kept")
        XCTAssertEqual(relaunched.editors(of: sintra, in: lisbon), [], "presence was not")
        let stored = try? String(contentsOf: folder.appendingPathComponent("shared.json"), encoding: .utf8)
        XCTAssertEqual(stored?.contains("until"), false)
    }

    func testRowsGoWithTheirCollectionAndOnWipe() async {
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        api.serverSetEditing(sam, page: sintra, in: lisbon)
        await engine.pull(.refresh)
        XCTAssertNotNil(engine.editing[lisbon])
        engine.wipe()
        XCTAssertTrue(engine.editing.isEmpty, "signed out")

        let again = self.engine()
        await again.pull(.joined)
        XCTAssertNotNil(again.editing[lisbon])
        api.serverRemoveMe(from: lisbon, why: .removed)
        await again.pull(.refresh)
        XCTAssertNil(again.library.collection(lisbon))
        XCTAssertTrue(again.editing.isEmpty, "removed: its rows go too")
    }

    // MARK: The fake server (route 16 and the sync's rows)

    func testTheFakeKeepsRoute16sRights() async throws {
        let lisbon = UUID()
        api.serverCreate(lisbon, title: "Lisbon", owner: ann, members: [ann: .owner, sam: .editor, me: .editor])
        let sintra = together("Sintra", in: lisbon)
        let pasteis = own("Pasteis", by: sam, in: lisbon)
        let mine = own("Ferry", by: me, in: lisbon)

        try await api.setPresence(editing: true, page: sintra, in: lisbon)
        try await api.setPresence(editing: true, page: mine, in: lisbon)
        await assertRefused(403, .forbiddenRole) { try await self.api.setPresence(editing: true, page: pasteis,
                                                                                    in: lisbon) }
        try await api.setPresence(editing: false, page: pasteis, in: lisbon)
        XCTAssertEqual(api.serverEditors(of: sintra, in: lisbon), [me])
        XCTAssertEqual(api.serverEditors(of: mine, in: lisbon), [me])
        XCTAssertEqual(api.serverEditors(of: pasteis, in: lisbon), [])

        await assertRefused(404, .notFound) { try await self.api.setPresence(editing: false, page: UUID(),
                                                                               in: lisbon) }
        await assertRefused(404, .notFound) { try await self.api.setPresence(editing: true, page: sintra,
                                                                               in: UUID()) }

        api.serverSetRole(.viewer, of: me, in: lisbon)
        await assertRefused(403, .forbiddenRole) { try await self.api.setPresence(editing: true, page: sintra,
                                                                                    in: lisbon) }
        try await api.setPresence(editing: false, page: sintra, in: lisbon)
        XCTAssertEqual(api.serverEditors(of: sintra, in: lisbon), [], "false: any member")

        api.serverSetRole(.owner, of: me, in: lisbon)
        await assertRefused(403, .forbiddenRole) { try await self.api.setPresence(editing: true, page: pasteis,
                                                                                    in: lisbon) }
        api.suspended = true
        await assertRefused(403, .suspended) { try await self.api.setPresence(editing: true, page: sintra,
                                                                                in: lisbon) }
        api.suspended = false
        api.serverSetRole(nil, of: me, in: lisbon)
        await assertRefused(403, .notMember) { try await self.api.setPresence(editing: false, page: sintra,
                                                                                in: lisbon) }
        XCTAssertEqual(api.calls.filter { $0 == "PUT presence" }.count, 11)
    }

    func testTheFakesRowsLast45SecondsOfMembersOnPagesThatStillExist() async throws {
        api.now = { [unowned self] in clock }
        let lisbon = UUID()
        api.serverCreate(lisbon, title: "Lisbon", owner: ann, members: [ann: .owner, sam: .editor, me: .editor])
        let sintra = together("Sintra", in: lisbon)
        let belem = together("Belem", in: lisbon)
        try await api.setPresence(editing: true, page: sintra, in: lisbon)
        api.serverSetEditing(sam, page: sintra, in: lisbon)
        api.serverSetEditing(ann, page: belem, in: lisbon)
        var rows = try await api.sync(cursors: [:]).collections.first?.editing ?? []
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.first { $0.userID == me }?.until, clock.addingTimeInterval(45))

        clock.addTimeInterval(30)
        try await api.setPresence(editing: true, page: sintra, in: lisbon)
        clock.addTimeInterval(20)
        rows = try await api.sync(cursors: [:]).collections.first?.editing ?? []
        XCTAssertEqual(rows.map(\.userID), [me], "only the row renewed 20 s ago still runs")

        api.serverSetEditing(sam, page: sintra, in: lisbon)
        api.serverSetEditing(ann, page: belem, in: lisbon)
        api.serverSetRole(nil, of: sam, in: lisbon)
        api.serverDelete(page: belem, in: lisbon)
        rows = try await api.sync(cursors: [:]).collections.first?.editing ?? []
        XCTAssertEqual(rows.map(\.userID), [me], "Sam left; Belem is gone")
        try await api.setPresence(editing: false, page: sintra, in: lisbon)
        rows = try await api.sync(cursors: [:]).collections.first?.editing ?? []
        XCTAssertEqual(rows, [])
    }
}
