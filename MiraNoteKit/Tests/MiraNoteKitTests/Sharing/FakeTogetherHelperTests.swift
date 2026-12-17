import XCTest
@testable import MiraNoteKit

/// ios #340: the fake server's seams for later UI tests -- another member
/// saving a page made together through the same checks as route 13, and
/// another member's account deleted as api #177's `purge_account` does.
final class FakeTogetherHelperTests: FakeTogetherCase {
    func testAnotherMembersSaveIsCheckedAsTheirsAndLogsNoCall() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])
        let calls = api.calls.count

        let wrongAuthor = PageSave(baseVersion: 1, mode: .together, doc: doc(items, authors: [sam]),
                                   snapshotAssetID: nil)
        XCTAssertThrowsError(try api.serverPut(page: page, in: lisbon, save: wrongAuthor, by: sam)) {
            XCTAssertEqual($0 as? SharingError, .refused(status: 422, reason: .authorMismatch, detail: nil))
        }
        let byKim = PageSave(baseVersion: 1, mode: .together, doc: doc(items, authors: [ann]), snapshotAssetID: nil)
        XCTAssertThrowsError(try api.serverPut(page: page, in: lisbon, save: byKim, by: kim)) {
            XCTAssertEqual($0 as? SharingError, .refused(status: 403, reason: .forbiddenRole, detail: nil))
        }
        let saved = try api.serverPut(page: page, in: lisbon, save: byKim, by: sam)

        XCTAssertEqual(saved.version, 2)
        XCTAssertEqual(api.calls.count, calls, "Sam's phone, not this one")
    }

    func testAnotherMemberEditsAPageMadeTogetherOnTopOfItsVersion() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])
        let photo = UUID()
        api.serverStore(asset: photo, data: Data("Sintra".utf8))
        let added = CanvasItem(content: .image(ImageRef(displayName: "p", fileName: "\(photo.uuidString).jpg")),
                               position: CGPoint(x: 150, y: 300))

        let saved = try api.serverEdit(page: page, in: lisbon, by: sam) { memory in
            memory.items[0].position.y += 40
            memory.items.append(added)
        }

        XCTAssertEqual(saved.version, 2)
        XCTAssertEqual(storedAuthors(page), [items[0].id.uuidString: ann, added.id.uuidString: sam],
                       "Ann's moved words stay Ann's; the photo is Sam's")
        XCTAssertEqual(stored(page)?.doc?.memory.items.first?.position.y, items[0].position.y + 40)
        XCTAssertEqual(api.registered[photo]?.pageID, page, "Sam's phone registered the photo for the page")
    }

    func testADeletedAccountsElementsLeaveAndTheirCollectionPassesToTheFirstEditor() async throws {
        let (page, items) = try await together(by: sam, elements: [sam, ann])
        let porto = UUID(), faro = UUID()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        api.serverCreate(porto, title: "Porto", owner: sam, members: [sam: .owner, kim: .viewer, lee: .editor,
                                                                      kai: .editor],
                         joined: [sam: day, kim: day + 60, lee: day + 120, kai: day + 180])
        api.serverCreate(faro, title: "Faro", owner: sam, members: [sam: .owner, kim: .viewer])
        api.serverSetName("Sam", for: sam)

        api.serverDeleteAccount(sam)

        XCTAssertEqual(storedIDs(page), [items[1].id], "Sam's words went from Lisbon")
        XCTAssertEqual(stored(page)?.authorID, ann, "and Sam's page there passed to Ann")
        api.me = lee
        let answer = try await api.sync(cursors: [:])
        let passed = try XCTUnwrap(answer.collections.first { $0.id == porto })
        XCTAssertEqual(passed.ownerID, lee, "Lee is the editor who joined first; Kim only views")
        XCTAssertEqual(passed.members?.map(\.userID).sorted(), [kai, kim, lee].sorted())
        XCTAssertFalse(api.serverHasCollection(faro), "no editor was left in Faro")
    }
}
