import XCTest
@testable import MiraNoteKit

/// ios #340: on the fake server, a member who leaves, is removed or is
/// blocked by the owner takes their elements off the pages made together,
/// as api #177's `purge_user` does: a page they started that still holds
/// someone else's elements passes to the earliest such author, a page left
/// without elements goes, and a changed page gets a new version without
/// its snapshot.
final class FakeTogetherLeaveTests: FakeTogetherCase {
    // MARK: What leaving does to a page

    func testALeavingMembersElementsLeaveAPageMadeTogether() async throws {
        let (page, items) = try await together(by: ann, elements: [ann, sam], snapshot: UUID())
        let before = try XCTUnwrap(stored(page))

        api.serverLeave(sam, from: lisbon)

        XCTAssertEqual(storedIDs(page), [items[0].id], "Sam's words went")
        XCTAssertEqual(storedAuthors(page), [items[0].id.uuidString: ann])
        XCTAssertEqual(stored(page)?.authorID, ann)
        XCTAssertEqual(stored(page)?.version, (before.version ?? 0) + 1, "a new version")
        XCTAssertNil(stored(page)?.snapshotAssetID, "no image of Sam's words is left")
        XCTAssertGreaterThan(stored(page)?.seq ?? 0, before.seq, "the others' next pull gets it")
    }

    func testAPageTheLeaverStartedPassesToTheEarliestOtherAuthor() async throws {
        let (page, items) = try await together(by: sam, elements: [sam, lee, kai])

        api.serverLeave(sam, from: lisbon)

        XCTAssertEqual(stored(page)?.authorID, kai, "Kai joined before Lee; Ann added nothing to it")
        XCTAssertEqual(storedIDs(page), [items[1].id, items[2].id])
        XCTAssertEqual(storedAuthors(page), [items[1].id.uuidString: lee, items[2].id.uuidString: kai])
    }

    func testAPageLeftWithoutElementsGoes() async throws {
        let annsPage = try await together(by: ann, elements: [sam]).page
        let samsPage = try await together(by: sam, elements: [sam]).page
        let seq = try XCTUnwrap(stored(samsPage)?.seq)

        api.serverLeave(sam, from: lisbon)

        XCTAssertNil(stored(annsPage), "Ann's page held only Sam's words")
        XCTAssertNil(stored(samsPage), "Sam's page held no one else's")
        XCTAssertEqual(api.serverHasCollection(lisbon), true)
        let sync = try await syncAsAnn(after: seq)
        XCTAssertEqual(Set(sync.filter(\.deleted).map(\.id)), [annsPage, samsPage], "both reach the others")
    }

    func testAPageWithoutTheLeaversElementsStaysAsItWas() async throws {
        let (page, _) = try await together(by: ann, elements: [ann, lee], snapshot: UUID())
        let before = try XCTUnwrap(stored(page))

        api.serverLeave(sam, from: lisbon)

        XCTAssertEqual(stored(page), before)
    }

    func testTheLeaversOwnPagesStillGo() async throws {
        let page = UUID()
        try await put(page, as: sam, base: 0, mode: .own, doc([text("Pasteis")], authors: [sam]))

        api.serverLeave(sam, from: lisbon)

        XCTAssertNil(stored(page))
    }

    // MARK: Leave, remove and block all do it

    func testLeavingFromThisPhoneTakesMyElements() async throws {
        let (page, items) = try await together(by: ann, elements: [ann, sam])

        api.me = sam
        try await api.removeMember(sam, from: lisbon)

        XCTAssertEqual(storedIDs(page), [items[0].id])
    }

    func testTheOwnerRemovingSomeoneTakesTheirElements() async throws {
        let (page, items) = try await together(by: ann, elements: [ann, sam])

        api.me = ann
        try await api.removeMember(sam, from: lisbon)

        XCTAssertEqual(storedIDs(page), [items[0].id])
        XCTAssertEqual(storedAuthors(page), [items[0].id.uuidString: ann])
    }

    func testTheOwnerBlockingSomeoneTakesTheirElements() async throws {
        let (page, items) = try await together(by: sam, elements: [sam, ann])

        api.me = ann
        try await api.block(sam)

        XCTAssertEqual(storedIDs(page), [items[1].id])
        XCTAssertEqual(stored(page)?.authorID, ann, "Sam's page passed to Ann")
    }

    /// Ann's sync answer from `seq` on: the pages written or deleted since.
    private func syncAsAnn(after seq: Int) async throws -> [SharedPageChange] {
        api.me = ann
        let answer = try await api.sync(cursors: [lisbon: seq])
        return answer.collections.first { $0.id == lisbon }?.pages ?? []
    }
}
