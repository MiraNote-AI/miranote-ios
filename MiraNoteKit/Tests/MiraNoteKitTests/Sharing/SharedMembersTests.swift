import XCTest
@testable import MiraNoteKit

/// ios #321 (IOS-7): leave, delete the collection, roles, removal and
/// handing over. Each changes the phone at once and queues its operation;
/// refusals stop as the outbox's do, and giving one up takes the server's
/// word again.
final class SharedMembersTests: SharedMembersCase {
    // MARK: Leave

    func testLeavingTakesTheCollectionOffAtOnceWithItsFilesWritesAndOrigins() async throws {
        let engine = engine()
        unmetered = true
        let porto = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        let collection = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        let mine = save("Tram", by: me, in: collection)
        save("Belem", by: ann, in: collection)
        await engine.pull(.refresh)
        XCTAssertEqual(files(engine).count, 2, "both photos came down")
        let journal = origin(engine, page: mine, in: collection)
        engine.enqueue(.putPage(pageID: mine), in: collection)

        try engine.leave(collection)

        XCTAssertNil(engine.library.collection(collection), "off this phone at once")
        XCTAssertEqual(kinds(engine), [.leave], "its waiting save went with it")
        XCTAssertEqual(engine.library.outbox.first?.title, "Lisbon")
        XCTAssertEqual(files(engine), [], "and its files")
        XCTAssertNil(engine.library.origins[journal], "and the origins of its copies")
        XCTAssertEqual(engine.library.removals, [], "the writer's own doing: no notice")

        await engine.pull(.refresh)
        XCTAssertNil(engine.library.collection(collection), "a pull skips it while the leave waits")
        XCTAssertNotNil(engine.library.collection(porto))

        await engine.drain()
        XCTAssertTrue(api.calls.contains("DELETE member"))
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertNil(api.serverPage(mine, in: collection), "the server takes their pages (api #177)")
        await engine.pull(.refresh)
        XCTAssertNil(engine.library.collection(collection))
    }

    /// Someone else leaves, on their phone (ios #323, flow 6): the next
    /// pull here takes them off the members and their pages off the
    /// collection, with their files; everyone else's stay.
    func testAnotherMembersLeaveTakesThemAndTheirPagesAtTheNextPull() async throws {
        let engine = engine()
        unmetered = true
        let collection = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor, sam: .editor])
        save("Tram 28", by: ann, in: collection)
        save("Pasteis", by: sam, in: collection)
        save("Sintra", by: sam, in: collection)
        save("Ferry", by: me, in: collection)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.collection(collection)?.pageCount(of: sam), 2)
        XCTAssertEqual(files(engine).count, 4, "every photo came down")

        api.serverLeave(sam, from: collection)
        XCTAssertEqual(titles(engine, collection).count, 4, "nothing changes here before the pull")
        await engine.pull(.refresh)

        let lisbon = try XCTUnwrap(engine.library.collection(collection), "the writer is still in")
        XCTAssertEqual(Set(lisbon.members.map(\.userID)), [ann, me], "Sam is off the members")
        XCTAssertEqual(titles(engine, collection), ["Ferry", "Tram 28"], "Sam's pages are gone, the rest stay")
        XCTAssertEqual(files(engine).count, 2, "and their photos with them")
        XCTAssertTrue(engine.library.outbox.isEmpty, "nothing to send")
        XCTAssertEqual(engine.library.removals, [], "no notice: the writer was not removed")
    }

    func testTheOwnerHandsOverBeforeLeavingMakeOwnerThenLeave() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor, sam: .viewer])
        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.leave(collection) }), .ownerMustTransfer)
        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.leave(collection, handingOverTo: sam) }),
                       .notAnEditor, "a viewer cannot be the owner")
        XCTAssertNotNil(engine.library.collection(collection), "nothing changed")

        try engine.leave(collection, handingOverTo: ann)

        XCTAssertNil(engine.library.collection(collection))
        XCTAssertEqual(kinds(engine), [.transferOwner(userID: ann), .leave], "make owner, then leave")
        await engine.drain()
        XCTAssertEqual(api.calls.suffix(2), ["POST owner", "DELETE member"])
        await engine.pull(.joined)
        XCTAssertNil(engine.library.collection(collection))
        api.me = ann
        let seen = try await api.sync(cursors: [:]).collections.first
        XCTAssertEqual(seen?.ownerID, ann, "Ann owns it")
        XCTAssertEqual(seen?.members?.map(\.userID).sorted(), [ann, sam].sorted(), "and the writer is gone")
    }

    func testARefusedHandoverHoldsTheLeaveAndGivingUpBringsTheCollectionBack() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor])
        api.failures["POST owner"] = [.refused(status: 409, reason: .collectionLimit, detail: nil)]
        try engine.leave(collection, handingOverTo: ann)

        await engine.drain()

        XCTAssertFalse(api.calls.contains("DELETE member"), "the leave waits behind the refused handover")
        let refused = try XCTUnwrap(engine.refusedChanges.first)
        XCTAssertEqual(refused.kind, .transferOwner(userID: ann))
        XCTAssertEqual(refused.failure?.reason, "collection_limit")
        XCTAssertEqual(refused.title, "Lisbon", "the alert can name it")
        XCTAssertEqual(SharingProblem(try XCTUnwrap(refused.failure)), .collectionLimit)

        await engine.giveUp(refused.id)

        XCTAssertTrue(engine.library.outbox.isEmpty, "the leave goes with it")
        XCTAssertEqual(engine.library.collection(collection)?.role, .owner, "back, as the server has it")
    }

    // MARK: Delete the collection

    func testDeletingForEveryoneTakesItOffAndTheServerDeletesIt() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor])
        let page = save("Tram", by: ann, in: collection)
        await engine.pull(.refresh)
        let journal = origin(engine, page: page, in: collection)

        try engine.deleteCollection(collection)

        XCTAssertNil(engine.library.collection(collection))
        XCTAssertNil(engine.library.origins[journal])
        XCTAssertEqual(kinds(engine), [.deleteCollection])
        XCTAssertEqual(engine.library.removals, [], "no notice for the owner")
        await engine.drain()
        XCTAssertFalse(api.serverHasCollection(collection))
    }

    func testANeverMadeCollectionJustGoesAndOnlyTheOwnerDeletes() async throws {
        let engine = engine()
        let made = try engine.createCollection(named: "Porto")
        try engine.deleteCollection(made)
        XCTAssertNil(engine.library.collection(made))
        XCTAssertTrue(engine.library.outbox.isEmpty)
        await engine.drain()
        XCTAssertEqual(api.calls, [], "the server never had it")

        let joined = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.deleteCollection(joined) }), .forbiddenRole)
        XCTAssertNotNil(engine.library.collection(joined))
    }

    /// A create that went and lost its answer may be on the server: the
    /// delete goes too, and a pull does not bring the collection back.
    func testACreateThatTimedOutIsDeletedOnTheServerToo() async throws {
        let engine = engine()
        // Still in Lisbon after Porto goes, so a pull runs.
        let lisbon = await lisbon(engine, members: [me: .owner])
        let made = try engine.createCollection(named: "Porto")
        api.failures["PUT collection"] = [.network(.timedOut)]
        await engine.drain()
        XCTAssertEqual(engine.library.outbox.first?.attempts, 1)
        // The PUT was applied there; only its answer was lost.
        api.serverCreate(made, title: "Porto", owner: me, members: [me: .owner])

        try engine.deleteCollection(made)
        XCTAssertNil(engine.library.collection(made))
        XCTAssertEqual(kinds(engine), [.deleteCollection])
        await engine.drain()
        XCTAssertFalse(api.serverHasCollection(made))
        XCTAssertTrue(engine.library.outbox.isEmpty)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.collections.map(\.id), [lisbon], "Porto is not back on Home")

        // One the server never got: the delete's 404 is done.
        let lost = try engine.createCollection(named: "Faro")
        api.failures["PUT collection"] = [.network(.offline)]
        await engine.drain()
        try engine.deleteCollection(lost)
        await engine.drain()
        XCTAssertEqual(api.calls.suffix(2), ["PUT collection", "DELETE collection"])
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    // MARK: Members

    func testARoleChangeShowsAtOnceIsSentOnceAndAPullKeepsIt() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor])

        try engine.setRole(.viewer, of: ann, in: collection)
        try engine.setRole(.editor, of: ann, in: collection)
        try engine.setRole(.viewer, of: ann, in: collection)

        XCTAssertEqual(engine.library.collection(collection)?.members.first { $0.userID == ann }?.role, .viewer)
        XCTAssertEqual(kinds(engine), [.setRole(userID: ann, role: .viewer)], "one operation, the last role")
        api.serverSetRole(.editor, of: sam, in: collection)
        await engine.pull(.refresh)
        let members = try XCTUnwrap(engine.library.collection(collection)?.members)
        XCTAssertEqual(members.first { $0.userID == ann }?.role, .viewer, "the waiting change stays")
        XCTAssertEqual(members.first { $0.userID == sam }?.role, .editor, "the server's other news comes in")

        await engine.drain()
        XCTAssertEqual(api.calls.filter { $0 == "PATCH member" }.count, 1)
        api.me = ann
        let asAnn = try await api.sync(cursors: [:])
        XCTAssertEqual(asAnn.collections.first?.role, .viewer)

        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.setRole(.owner, of: ann, in: collection) }),
                       .other("invalid_role"))
        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.setRole(.viewer, of: me, in: collection) }),
                       .notFound, "not on the writer's own row")
    }

    func testRemovingSomeoneTakesThemAndTheirPagesAtOnce() async throws {
        let engine = engine()
        unmetered = true
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor, sam: .editor])
        save("Tram", by: ann, in: collection)
        save("Belem", by: ann, in: collection)
        save("Pasteis", by: sam, in: collection)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.collection(collection)?.pageCount(of: ann), 2)

        try engine.removeMember(ann, from: collection)

        XCTAssertEqual(engine.library.collection(collection)?.members.map(\.userID).sorted(), [me, sam].sorted())
        XCTAssertEqual(titles(engine, collection), ["Pasteis"], "Ann's pages go with her")
        XCTAssertEqual(files(engine).count, 1, "and their files")
        XCTAssertEqual(kinds(engine), [.removeMember(userID: ann)])
        await engine.drain()
        await engine.pull(.refresh)
        XCTAssertEqual(titles(engine, collection), ["Pasteis"])
        XCTAssertFalse(engine.library.collection(collection)?.members.contains { $0.userID == ann } ?? true)
    }

    func testMakeOwnerHandsItOverAndTheWriterBecomesAnEditor() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor, sam: .viewer])
        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.makeOwner(sam, of: collection) }), .notAnEditor)

        try engine.makeOwner(ann, of: collection)

        let local = try XCTUnwrap(engine.library.collection(collection))
        XCTAssertEqual(local.ownerID, ann)
        XCTAssertEqual(local.role, .editor)
        XCTAssertEqual(local.members.first { $0.userID == ann }?.role, .owner)
        XCTAssertEqual(local.members.first { $0.userID == me }?.role, .editor)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.collection(collection)?.role, .editor, "a pull keeps it while it waits")
        await engine.drain()
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.collection(collection)?.ownerID, ann, "the server agrees")
        XCTAssertEqual(refusal(XCTAssertThrowsAndReturn { try engine.removeMember(sam, from: collection) }),
                       .forbiddenRole, "only the owner manages members")
    }

    func testARefusedMakeOwnerIsUndoneWhenGivenUp() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor])
        api.serverSetRole(.viewer, of: ann, in: collection)
        try engine.makeOwner(ann, of: collection)

        await engine.drain()

        let refused = try XCTUnwrap(engine.refusedChanges.first)
        XCTAssertEqual(refused.failure?.reason, "not_an_editor")
        XCTAssertEqual(SharingProblem(try XCTUnwrap(refused.failure)), .notAnEditor)
        XCTAssertEqual(engine.library.collection(collection)?.ownerID, ann, "until given up, as made here")

        await engine.giveUp(refused.id)

        let back = try XCTUnwrap(engine.library.collection(collection))
        XCTAssertEqual(back.role, .owner)
        XCTAssertEqual(back.ownerID, me)
        XCTAssertEqual(back.members.first { $0.userID == ann }?.role, .viewer)
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testARefusedLeaveComesBackWhenGivenUp() async throws {
        let engine = engine()
        let collection = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor])
        save("Tram", by: ann, in: collection)
        await engine.pull(.refresh)
        api.failures["DELETE member"] = [.refused(status: 409, reason: .ownerMustTransfer, detail: nil)]
        try engine.leave(collection)
        await engine.drain()
        let refused = try XCTUnwrap(engine.refusedChanges.first)
        XCTAssertEqual(refused.kind, .leave)
        XCTAssertEqual(SharingProblem(try XCTUnwrap(refused.failure)), .ownerMustTransfer)

        await engine.giveUp(refused.id)

        XCTAssertEqual(titles(engine, collection), ["Tram"], "back with its pages")
    }
}
