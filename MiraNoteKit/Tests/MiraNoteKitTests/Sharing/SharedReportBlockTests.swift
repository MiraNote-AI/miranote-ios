import XCTest
@testable import MiraNoteKit

/// ios #322 (IOS-8): reports and blocks as direct calls, the note as the
/// server counts it, the blocked set from the sync, and a suspended
/// writer's refusals. On the fake server, which answers routes 19 and 20
/// as api #187 and #188 do.
@MainActor
final class SharedReportBlockTests: SharedMembersCase {
    // MARK: The note

    func testTheNoteCountsUnicodeScalarsAfterTrimming() {
        let ascii = String(repeating: "a", count: 500)
        XCTAssertEqual(SharedReport.noteLength("  \(ascii)\n "), 500, "trimmed first")
        XCTAssertEqual(SharedReport.noteLength(ascii + "a"), 501)
        // "e" and a combining accent: one character, two scalars, as the server counts.
        let accented = String(repeating: "e\u{0301}", count: 251)
        XCTAssertEqual(accented.count, 251)
        XCTAssertEqual(SharedReport.noteLength(accented), 502, "over 500, though 251 characters")
        XCTAssertEqual(SharedReport.noteLength(String(repeating: "\u{00E9}", count: 500)), 500, "two-byte")
        XCTAssertEqual(SharedReport.noteLength(" \n\t "), 0)
    }

    func testTheNoteKeepsLineBreaksAndTabsAndDropsOtherControls() {
        XCTAssertEqual(SharedReport.note("  one\r\ntwo\rthree\tfour\u{1B}[31m \n"), "one\ntwo\nthree\tfour[31m")
        XCTAssertNil(SharedReport.note(" \u{0}\n"))
        XCTAssertNil(SharedReport(collectionID: UUID(), reason: .spam, note: "   ").note, "nothing sent when empty")
    }

    // MARK: Reports

    func testAMemberReportsAPageAndAPerson() async throws {
        let engine = engine()
        let collection = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor, sam: .viewer])
        let page = save("Tram 28", by: ann, in: collection)
        try await engine.report(SharedReport(collectionID: collection, pageID: page, userID: ann, reason: .violence,
                                             note: "Look at the second photo."))
        try await engine.report(SharedReport(collectionID: collection, userID: sam, reason: .spam))
        XCTAssertEqual(api.serverReports, [
            SharedReport(collectionID: collection, pageID: page, userID: ann, reason: .violence,
                         note: "Look at the second photo."),
            SharedReport(collectionID: collection, userID: sam, reason: .spam)
        ])
        XCTAssertTrue(engine.library.outbox.isEmpty, "a direct call: nothing queued")
    }

    /// api #188: a link holder who has not joined sends only the token, and
    /// the report is stored against the link's collection.
    func testALinkHolderReportsWithTheTokenAlone() async throws {
        let engine = engine()
        api.now = { [unowned self] in clock }
        let porto = UUID()
        api.serverCreate(porto, title: "Porto", owner: ann, members: [ann: .owner])
        api.serverLink("porto-live", to: porto, role: .editor)
        try await engine.report(SharedReport(linkToken: "porto-live", reason: .sexual))
        XCTAssertEqual(api.serverReports.first?.collectionID, porto)
        XCTAssertEqual(api.serverReports.first?.linkToken, "porto-live")

        api.serverLink("porto-reset", to: porto, role: .editor, revoked: true)
        api.serverLink("porto-old", to: porto, role: .viewer, expiresAt: clock.addingTimeInterval(-60))
        for token in ["porto-reset", "porto-old", "garbage"] {
            let error = await refusal(of: SharedReport(linkToken: token, reason: .spam), engine)
            XCTAssertEqual(error, .refused(status: 403, reason: .notMember, detail: nil), token)
        }
        var neither = SharedReport(linkToken: "x", reason: .spam)
        neither.linkToken = nil
        let invalid = await refusal(of: neither, engine)
        XCTAssertEqual(invalid, .refused(status: 422, reason: .other("invalid_request"), detail: nil))
        XCTAssertEqual(api.serverReports.count, 1, "nothing else stored")
    }

    func testTheTwentyFirstReportOfTheDayIsRateLimited() async throws {
        let engine = engine()
        api.now = { [unowned self] in clock }
        let collection = await lisbon(engine, members: [me: .owner])
        for _ in 0..<20 { try await engine.report(SharedReport(collectionID: collection, reason: .other)) }
        let error = await refusal(of: SharedReport(collectionID: collection, reason: .other), engine)
        XCTAssertEqual(error, .rateLimited(retryAfter: 24 * 3600))
        XCTAssertEqual(error.map(SharingProblem.init), .rateLimited)
        var long = SharedReport(collectionID: collection, reason: .other)
        long.note = String(repeating: "a", count: 501)
        clock = clock.addingTimeInterval(24 * 3600 + 1)
        let tooLong = await refusal(of: long, engine)
        XCTAssertEqual(tooLong, .refused(status: 422, reason: .invalidNote, detail: nil), "the server's own check")
        try await engine.report(SharedReport(collectionID: collection, reason: .other))
        XCTAssertEqual(api.serverReports.count, 21, "a day later it goes")
    }

    func testSignedOutNothingIsSent() async {
        let engine = SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { nil },
                                   runsOnItsOwn: false)
        let error = await refusal(of: SharedReport(linkToken: "t", reason: .spam), engine)
        XCTAssertEqual(error, .signedOut)
        do {
            try await engine.block(ann)
            XCTFail("blocked signed out")
        } catch {
            XCTAssertEqual(error as? SharingError, .signedOut)
        }
        XCTAssertEqual(api.calls, [])
    }

    // MARK: The blocked set

    func testTheBlockedSetComesFromTheSyncIsKeptAndIsReplacedByEachPull() async throws {
        api.serverBlock(sam)
        let engine = engine()
        let collection = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor, sam: .editor])
        save("Pasteis", by: sam, in: collection)
        save("Tram 28", by: ann, in: collection)
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.blockedUserIDs, [sam])
        let shown = engine.library.collection(collection)?.visiblePages(hiding: engine.library.blockedUserIDs)
        XCTAssertEqual(shown?.map(\.doc.memory.title), ["Tram 28"], "Sam's page is hidden")
        XCTAssertEqual(titles(engine, collection), ["Pasteis", "Tram 28"], "but kept")

        let relaunched = self.engine()
        XCTAssertEqual(relaunched.library.blockedUserIDs, [sam], "persisted in shared.json")

        try await api.unblock(sam)
        await relaunched.pull(.refresh)
        XCTAssertEqual(relaunched.library.blockedUserIDs, [], "the sync's list replaces this phone's")
    }

    func testTheBlockedSetIsWipedWithTheRest() async throws {
        api.serverBlock(sam)
        let engine = engine()
        _ = await lisbon(engine, members: [me: .owner])
        XCTAssertEqual(engine.library.blockedUserIDs, [sam])
        engine.accountChanged(.signedOut)
        XCTAssertEqual(engine.library.blockedUserIDs, [])
        XCTAssertEqual(self.engine().library.blockedUserIDs, [], "gone from the disk too")
    }

    /// A `shared.json` from before ios #322 has no blocked set: it reads.
    func testALibraryWrittenBeforeTheBlockedSetReads() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = #"{"accountID": "\#(me)", "collections": [], "outbox": [], "origins": {}, "removals": [], "#
            + #""displayName": "Mia"}"#
        try Data(old.utf8).write(to: folder.appendingPathComponent("shared.json"))
        let engine = engine()
        XCTAssertEqual(engine.library.displayName, "Mia", "read, not set aside")
        XCTAssertEqual(engine.library.blockedUserIDs, [])
    }

    // MARK: Block and unblock

    /// In a collection someone else owns, a block hides the person's pages
    /// and leaves the members as they are.
    func testABlockHidesTheirPagesWhereTheWriterIsAMember() async throws {
        let engine = engine()
        let collection = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor, sam: .editor])
        save("Tram 28", by: ann, in: collection)
        save("Pasteis", by: sam, in: collection)
        await engine.pull(.refresh)
        try await engine.block(ann)
        XCTAssertEqual(api.serverBlocked, [ann])
        XCTAssertEqual(engine.library.blockedUserIDs, [ann])
        let lisbon = try XCTUnwrap(engine.library.collection(collection))
        XCTAssertEqual(lisbon.visiblePages(hiding: engine.library.blockedUserIDs).map(\.doc.memory.title),
                       ["Pasteis"])
        XCTAssertEqual(Set(lisbon.members.map(\.userID)), [ann, me, sam], "the owner stays the owner")
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    /// In the writer's own collection the server removes them with their
    /// pages (api #187): the phone does the same at once and queues nothing.
    func testABlockRemovesThemFromTheWritersOwnCollectionsQueuingNothing() async throws {
        let engine = engine()
        unmetered = true
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor, sam: .viewer])
        let tram = save("Tram 28", by: ann, in: collection)
        save("Ferry", by: me, in: collection)
        await engine.pull(.refresh)
        let journal = origin(engine, page: tram, in: collection)
        XCTAssertEqual(files(engine).count, 2)
        try engine.setRole(.viewer, of: ann, in: collection)
        let before = api.calls.count

        try await engine.block(ann)
        let calls = Array(api.calls[before...])
        XCTAssertEqual(calls.first, "PUT block")
        XCTAssertFalse(calls.contains("PATCH member"), "the waiting role change was dropped, not sent")
        XCTAssertFalse(calls.contains("DELETE member"), "the server removed her")
        let lisbon = try XCTUnwrap(engine.library.collection(collection))
        XCTAssertEqual(Set(lisbon.members.map(\.userID)), [me, sam])
        XCTAssertEqual(titles(engine, collection), ["Ferry"])
        XCTAssertNil(engine.library.origins[journal])
        XCTAssertEqual(files(engine).count, 1, "her photo is forgotten")
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertNil(api.serverPage(tram, in: collection), "on the server too")
        XCTAssertTrue(calls.contains("POST sync"), "then a pull, which agrees")
        XCTAssertEqual(Set(engine.library.collection(collection)?.members.map(\.userID) ?? []), [me, sam])
        let refused = await refusal(joining: collection, as: ann)
        XCTAssertEqual(refused, .refused(status: 403, reason: .cannotJoin, detail: nil), "she cannot come back in")
    }

    func testUnblockShowsTheirPagesAgainButDoesNotBringThemBack() async throws {
        let engine = engine()
        let theirs = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor, sam: .editor])
        save("Pasteis", by: sam, in: theirs)
        let mine = UUID()
        api.serverCreate(mine, title: "Porto", owner: me, members: [me: .owner, sam: .editor])
        await engine.pull(.refresh)
        try await engine.block(sam)
        XCTAssertEqual(engine.library.collection(mine)?.members.map(\.userID), [me])

        try await engine.unblock(sam)
        XCTAssertEqual(api.serverBlocked, [])
        XCTAssertEqual(engine.library.blockedUserIDs, [])
        XCTAssertEqual(engine.library.collection(theirs)?.visiblePages(hiding: []).map(\.doc.memory.title),
                       ["Pasteis"], "shown again")
        XCTAssertEqual(engine.library.collection(mine)?.members.map(\.userID), [me], "still out of Porto")
        XCTAssertEqual(Array(api.calls.suffix(2)), ["DELETE block", "POST sync"])
    }

    func testTheBlockedListIsNewestFirstWithNamesOrNone() async throws {
        let engine = engine()
        _ = await lisbon(engine, owner: ann, members: [ann: .owner, me: .editor, sam: .editor])
        api.serverSetName("Ann Lee", for: ann)
        try await engine.block(sam)
        try await engine.block(ann)
        try await engine.block(ann)
        let people = try await engine.blockedPeople()
        XCTAssertEqual(people, [BlockedUser(userID: ann, displayName: "Ann Lee"),
                                BlockedUser(userID: sam, displayName: nil)])
        api.failures["PUT block"] = [.network(.offline)]
        do {
            try await engine.block(me)
            XCTFail("offline")
        } catch {
            XCTAssertEqual(error as? SharingError, .network(.offline))
        }
        XCTAssertEqual(engine.library.blockedUserIDs, [ann, sam], "nothing changes on a failure")
    }

    // MARK: Suspended

    /// api #178: a suspended writer's write is refused for good. The
    /// outbox stops it with `suspended` and does not try it again.
    func testSuspendedStopsAnOutboxOperationWithoutARetry() async throws {
        let engine = engine()
        let collection = await lisbon(engine, members: [me: .owner, ann: .editor])
        api.suspended = true
        try engine.rename(collection, to: "Porto")
        await engine.drain()
        let stopped = try XCTUnwrap(engine.library.outbox.first)
        XCTAssertEqual(stopped.failure, SharingFailure(status: 403, reason: "suspended"))
        XCTAssertEqual(stopped.attempts, 0, "not counted as a try")
        XCTAssertNil(stopped.notBefore, "no backoff: nothing waits to go again")
        XCTAssertEqual(engine.refusedChanges.map(\.id), [stopped.id], "Home says why")
        XCTAssertEqual(SharingProblem(try XCTUnwrap(stopped.failure)), .suspended)
        let sent = api.calls.count
        clock = clock.addingTimeInterval(3600)
        await engine.drain()
        XCTAssertEqual(api.calls.count, sent, "not sent again")

        // Reports and blocks still go (api #178).
        try await engine.report(SharedReport(collectionID: collection, userID: ann, reason: .harassment))
        try await engine.block(ann)
        XCTAssertEqual(api.serverBlocked, [ann])
    }

    // MARK: Helpers

    private func refusal(of report: SharedReport, _ engine: SharingEngine) async -> SharingError? {
        do {
            try await engine.report(report)
            return nil
        } catch {
            return error as? SharingError
        }
    }

    /// `userID` asks to join `collection` through its live editor link.
    private func refusal(joining collection: UUID, as userID: String) async -> SharingError? {
        let caller = api.me
        api.me = userID
        defer { api.me = caller }
        api.serverLink("lisbon-live", to: collection, role: .editor)
        do {
            _ = try await api.join(token: "lisbon-live", displayName: "Ann")
            return nil
        } catch {
            return error as? SharingError
        }
    }
}
