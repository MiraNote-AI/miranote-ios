import XCTest
@testable import MiraNoteKit

/// ios #340: design.md 2.1's save on the fake server. Sam's save meets a
/// 409 because Ann saved first; the merge of base, Sam's page and Ann's
/// goes on top of Ann's version and passes the server's author check.
final class SharedPageMergeServerTests: FakeTogetherCase {
    func testTheMergedPagePassesTheServersAuthorCheckOnTopOfTheirs() async throws {
        let (page, items) = try await together(by: ann, elements: [ann, ann])
        let (kept, changed) = (items[0], items[1])
        let base = try XCTUnwrap(stored(page)?.doc)
        // Sam, on his phone: moves Ann's second line and adds his own.
        var mine = base
        let samsLine = text("and Sam's line", top: 400)
        mine.memory.items = [kept, moved(changed), samsLine]
        mine.authors[samsLine.id.uuidString] = sam
        // Ann, first: deletes that line and adds another.
        let annsLine = text("Ann again", top: 600)
        try await put(page, as: ann, base: 1, doc([kept, annsLine], authors: [ann, ann]))

        let conflict = await refusal(page, as: sam, base: 1, mine)
        XCTAssertEqual(conflict, .versionConflict(currentVersion: 2))
        api.me = sam
        let theirs = try await api.page(page, in: lisbon)
        let asMine = await refusal(page, as: sam, base: 2, mine)
        XCTAssertEqual(asMine, .authorMismatch, "the line Sam brought back must be his")

        let result = SharedPageMerge.merge(base: base, mine: mine, theirs: try XCTUnwrap(theirs.doc), saver: sam)
        let saved = try await put(page, as: sam, base: 2, result.doc)

        XCTAssertEqual(saved.version, 3)
        XCTAssertTrue(result.theirsChanged, "Sam is told Ann also changed the page")
        XCTAssertEqual(Set(storedIDs(page)), [kept.id, changed.id, samsLine.id, annsLine.id])
        XCTAssertEqual(storedAuthors(page), [kept.id.uuidString: ann, changed.id.uuidString: sam,
                                             samsLine.id.uuidString: sam, annsLine.id.uuidString: ann])
    }

    private func moved(_ item: CanvasItem) -> CanvasItem {
        var moved = item
        moved.position.x += 20
        return moved
    }
}
