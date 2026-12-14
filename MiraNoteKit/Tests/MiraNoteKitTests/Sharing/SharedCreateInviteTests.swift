import XCTest
@testable import MiraNoteKit

/// ios #317 (IOS-2): the name others see, a shared collection made and
/// renamed through the outbox, the invite links (owner and editors share,
/// only the owner resets, viewers get none: Q5), and what a refusal says.
@MainActor
final class SharedCreateInviteTests: SharingSyncCase {
    // MARK: Names and titles (api #174's rules)

    func testNamesAreTrimmedOneToFortyCodePointsWithoutControlCharacters() {
        XCTAssertEqual(SharedNaming.displayName("  Ada Park \n"), "Ada Park")
        XCTAssertEqual(SharedNaming.displayName(String(repeating: "a", count: 40))?.count, 40)
        XCTAssertNil(SharedNaming.displayName(String(repeating: "a", count: 41)))
        XCTAssertNil(SharedNaming.displayName("   "))
        XCTAssertNil(SharedNaming.displayName(""))
        XCTAssertNil(SharedNaming.displayName("Ada\u{0}Park"), "NUL")
        XCTAssertNil(SharedNaming.displayName("Ada\u{7}"), "a control character")
        // 40 Chinese characters are 40 code points; a family emoji is one
        // character but 7 code points, as the server counts.
        XCTAssertNotNil(SharedNaming.displayName(String(repeating: "\u{5F20}", count: 40)))
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        XCTAssertNil(SharedNaming.displayName(String(repeating: family, count: 6)), "42 code points")
    }

    func testTitlesAreOneToEightyCodePoints() {
        XCTAssertEqual(SharedNaming.title(" Lisbon, May "), "Lisbon, May")
        XCTAssertNotNil(SharedNaming.title(String(repeating: "t", count: 80)))
        XCTAssertNil(SharedNaming.title(String(repeating: "t", count: 81)))
        XCTAssertNil(SharedNaming.title("\t\n"))
        XCTAssertNil(SharedNaming.title("Lisbon\u{1B}"))
    }

    // MARK: The name others see

    func testTheFirstShareAsksForANameThenNoMore() async throws {
        let engine = engine()
        XCTAssertTrue(engine.needsDisplayName)
        try await engine.setDisplayName("  Ada Park ")
        XCTAssertEqual(api.serverDisplayName, "Ada Park")
        XCTAssertEqual(engine.library.displayName, "Ada Park")
        XCTAssertFalse(engine.needsDisplayName)
        XCTAssertTrue(engine.library.outbox.isEmpty, "sent at once")
        XCTAssertFalse(self.engine().needsDisplayName, "kept in shared.json")
    }

    func testANameOfflineWaitsInTheOutbox() async throws {
        let engine = engine()
        api.failures["PUT profile"] = [.network(.offline)]
        try await engine.setDisplayName("Ada")
        XCTAssertFalse(engine.needsDisplayName)
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.setProfile(displayName: "Ada")])
        await engine.drain()
        XCTAssertEqual(api.serverDisplayName, "Ada")
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testANameTheServerWouldRefuseIsNotSent() async {
        let engine = engine()
        do {
            try await engine.setDisplayName(String(repeating: "a", count: 41))
            XCTFail("refused")
        } catch {
            XCTAssertEqual(SharingProblem(error), .invalidName)
        }
        api.failures["PUT profile"] = [.refused(status: 422, reason: .invalidName, detail: nil)]
        do {
            try await engine.setDisplayName("Ada")
            XCTFail("refused")
        } catch {
            XCTAssertEqual(SharingProblem(error), .invalidName)
        }
        XCTAssertEqual(api.calls, ["PUT profile"], "the long name never went")
        XCTAssertTrue(engine.needsDisplayName)
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    // MARK: Create and rename

    func testANewCollectionShowsAtOnceAndIsMadeThroughTheOutbox() async throws {
        let engine = engine()
        let id = try engine.createCollection(named: "  Lisbon, May ")
        let made = try XCTUnwrap(engine.library.collection(id))
        XCTAssertEqual(made.title, "Lisbon, May")
        XCTAssertEqual(made.role, .owner)
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.createCollection(title: "Lisbon, May")])
        XCTAssertTrue(api.calls.isEmpty, "nothing sent yet")
        await engine.drain()
        XCTAssertEqual(api.serverTitle(of: id), "Lisbon, May")
        XCTAssertThrowsError(try engine.createCollection(named: " ")) {
            XCTAssertEqual(SharingProblem($0), .invalidTitle)
        }
    }

    func testRenameChangesTheTitleHereAndOnTheServer() async throws {
        let engine = engine()
        let id = try engine.createCollection(named: "Lisbon")
        await engine.drain()
        try engine.rename(id, to: "Lisbon, May")
        XCTAssertEqual(engine.library.collection(id)?.title, "Lisbon, May")
        try engine.rename(id, to: "Lisbon and Porto")
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.renameCollection(title: "Lisbon and Porto")],
                       "one rename waits, with the newest title")
        // A pull before the rename goes keeps the title made here.
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.collection(id)?.title, "Lisbon and Porto")
        await engine.drain()
        XCTAssertEqual(api.serverTitle(of: id), "Lisbon and Porto")
        await engine.pull(.refresh)
        XCTAssertEqual(engine.library.collection(id)?.title, "Lisbon and Porto")
    }

    func testARenameBeforeTheCreateWentNamesTheCreate() async throws {
        let engine = engine()
        let id = try engine.createCollection(named: "Lisbon")
        try engine.rename(id, to: "Porto")
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.createCollection(title: "Porto")])
        await engine.drain()
        XCTAssertEqual(api.calls, ["PUT collection"], "one create, no rename")
        XCTAssertEqual(api.serverTitle(of: id), "Porto")
    }

    func testOnlyTheOwnerRenames() async throws {
        let engine = engine()
        let lisbon = await joined(engine)
        XCTAssertThrowsError(try engine.rename(lisbon, to: "Mine")) {
            XCTAssertEqual(SharingProblem($0), .notAllowed)
        }
        XCTAssertEqual(engine.library.collection(lisbon)?.title, "Lisbon")
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    // MARK: Invite links

    func testTheOwnerGetsOneLinkPerRoleForFourteenDaysAndResetsIt() async throws {
        let engine = engine()
        api.now = { [unowned self] in clock }
        let id = try engine.createCollection(named: "Lisbon")
        await engine.drain()
        let editor = try await engine.inviteLink(for: id, role: .editor)
        let viewer = try await engine.inviteLink(for: id, role: .viewer)
        XCTAssertEqual(editor.role, .editor)
        XCTAssertEqual(viewer.role, .viewer)
        XCTAssertNotEqual(editor.url, viewer.url)
        XCTAssertEqual(editor.expiresAt, clock.addingTimeInterval(14 * 24 * 3600))
        let again = try await engine.inviteLink(for: id, role: .editor)
        XCTAssertEqual(again, editor, "the live link, not a new one")
        let reset = try await engine.inviteLink(for: id, role: .editor, reset: true)
        XCTAssertNotEqual(reset.url, editor.url)
        let afterReset = try await engine.inviteLink(for: id, role: .editor)
        XCTAssertEqual(afterReset, reset)
    }

    func testEditorsShareButOnlyTheOwnerResetsAndViewersGetNoLink() async throws {
        let engine = engine()
        let lisbon = await joined(engine)
        let link = try await engine.inviteLink(for: lisbon, role: .viewer)
        XCTAssertEqual(link.role, .viewer)
        do {
            _ = try await engine.inviteLink(for: lisbon, role: .viewer, reset: true)
            XCTFail("an editor cannot reset")
        } catch {
            XCTAssertEqual(SharingProblem(error), .notAllowed)
        }

        let porto = UUID()
        api.serverCreate(porto, title: "Porto", owner: ann, members: [ann: .owner, me: .viewer])
        await engine.pull(.refresh)
        do {
            _ = try await engine.inviteLink(for: porto, role: .editor)
            XCTFail("a viewer gets no link")
        } catch {
            XCTAssertEqual(SharingProblem(error), .notAllowed)
        }
    }

    func testALinkForACollectionStillWaitingMakesItFirst() async throws {
        let engine = engine()
        let id = try engine.createCollection(named: "Lisbon")
        _ = try await engine.inviteLink(for: id, role: .editor)
        XCTAssertEqual(api.calls, ["PUT collection", "POST link"])
        XCTAssertTrue(engine.library.outbox.isEmpty, "made: the outbox does not send it again")
        await engine.drain()
        XCTAssertEqual(api.calls.filter { $0 == "PUT collection" }.count, 1)
    }

    func testOfflineALinkSaysOfflineAndTheCreateStillWaits() async throws {
        let engine = engine()
        let id = try engine.createCollection(named: "Lisbon")
        api.failures["PUT collection"] = [.network(.offline)]
        do {
            _ = try await engine.inviteLink(for: id, role: .editor)
            XCTFail("offline")
        } catch {
            XCTAssertEqual(SharingProblem(error), .offline)
        }
        XCTAssertEqual(engine.library.outbox.map(\.kind), [.createCollection(title: "Lisbon")])
        XCTAssertNotNil(engine.library.collection(id), "still on Home")
    }

    // MARK: Refusals

    func testARefusedCreateIsToldThenLeavesThePhone() async throws {
        let engine = engine()
        let id = try engine.createCollection(named: "Lisbon")
        api.failures["PUT collection"] = [.refused(status: 409, reason: .collectionLimit, detail: nil)]
        await engine.drain()
        let refused = try XCTUnwrap(engine.refusedTitles.first)
        XCTAssertEqual(refused.collectionID, id)
        XCTAssertEqual(SharingProblem(try XCTUnwrap(refused.failure)), .collectionLimit)
        do {
            _ = try await engine.inviteLink(for: id, role: .editor)
            XCTFail("never made")
        } catch {
            XCTAssertEqual(SharingProblem(error), .collectionLimit)
        }
        await engine.giveUp(refused.id)
        XCTAssertNil(engine.library.collection(id))
        XCTAssertTrue(engine.library.outbox.isEmpty)
        XCTAssertEqual(engine.library.removals, [], "the writer's own: no notice")
    }

    func testARefusedRenameTakesTheServersTitleBack() async throws {
        let engine = engine()
        let id = try engine.createCollection(named: "Lisbon")
        await engine.drain()
        try engine.rename(id, to: "Porto")
        api.failures["PUT collection"] = [.refused(status: 403, reason: .forbiddenRole, detail: nil)]
        await engine.drain()
        let refused = try XCTUnwrap(engine.refusedTitles.first)
        XCTAssertEqual(SharingProblem(try XCTUnwrap(refused.failure)), .notAllowed)
        await engine.giveUp(refused.id)
        XCTAssertEqual(engine.library.collection(id)?.title, "Lisbon")
        XCTAssertTrue(engine.library.outbox.isEmpty)
    }

    func testProblemsInTheWritersTerms() {
        XCTAssertEqual(SharingProblem(SharingError.network(.offline)), .offline)
        XCTAssertEqual(SharingProblem(SharingError.network(.unreachable)), .offline)
        XCTAssertEqual(SharingProblem(SharingError.rateLimited(retryAfter: 60)), .rateLimited)
        XCTAssertEqual(SharingProblem(SharingError.refused(status: 409, reason: .collectionLimit, detail: nil)),
                       .collectionLimit)
        XCTAssertEqual(SharingProblem(SharingError.refused(status: 403, reason: .notMember, detail: nil)), .gone)
        XCTAssertEqual(SharingProblem(SharingError.signedOut), .signedOut)
        XCTAssertEqual(SharingProblem(SharingError.unavailable(status: 503)), .failed)
        XCTAssertEqual(SharingProblem(SharingFailure(status: 422, reason: "invalid_title")), .invalidTitle)
        XCTAssertEqual(SharingProblem(SharingFailure(status: 422, reason: "invalid_name")), .invalidName)
        XCTAssertEqual(SharingProblem(SharingFailure(status: 400, reason: "something_new")), .failed)
    }

    // MARK: The link's day

    func testTheLinkLineNamesTheDayBothLinksStillWork() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day = { (number: Int) in
            DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: utc,
                           year: 2026, month: 12, day: number, hour: 15).date ?? Date()
        }
        let url = try XCTUnwrap(URL(string: "https://share.miranote.app/s/x"))
        let editor = SharedLink(linkID: UUID(), role: .editor, url: url, expiresAt: day(28))
        let viewer = SharedLink(linkID: UUID(), role: .viewer, url: url, expiresAt: day(21))
        XCTAssertEqual(SharedLinkText.until([editor, viewer], locale: Locale(identifier: "en_US"), timeZone: utc),
                       "Dec 21", "the earlier: both work until then")
        XCTAssertEqual(SharedLinkText.until([editor], locale: Locale(identifier: "en_US"), timeZone: utc), "Dec 28")
        XCTAssertEqual(SharedLinkText.until([editor], locale: Locale(identifier: "zh-Hans"), timeZone: utc),
                       "12\u{6708}28\u{65E5}")
        // The phone's own day: 15:00 UTC on the 28th is the 29th in Tokyo.
        XCTAssertEqual(SharedLinkText.until([editor], locale: Locale(identifier: "en_US"),
                                            timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))), "Dec 29")
        XCTAssertNil(SharedLinkText.until([], locale: Locale(identifier: "en_US")))
    }

    func testTheProfileNameIsReadWithoutMakingAProfile() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "shared-name-\(UUID().uuidString)"))
        XCTAssertEqual(LocalProfile.savedName(in: defaults), "")
        try LocalProfile(defaults: defaults, images: ImageFileStore(directory: folder)).save(name: "Ada", avatar: nil)
        XCTAssertEqual(LocalProfile.savedName(in: defaults), "Ada")
    }
}
