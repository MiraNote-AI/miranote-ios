import XCTest
@testable import MiraNoteKit

/// ios #340: design.md 2.2's merge for pages made together. One test per
/// row of its table, then the cases around it: an id added on both sides,
/// the page fields, the order and the authors.
final class SharedPageMergeTests: SharedPageMergeCase {
    // MARK: design.md 2.2, one row each

    func testAnElementOnlyMineAddedIsKeptAndIsTheSavers() {
        let added = text("ola", down: 500)

        let result = merge(mine: page([words, photo, added]), theirs: base)

        XCTAssertEqual(ids(result), [words.id, photo.id, added.id])
        XCTAssertEqual(author(result, added.id), me)
        XCTAssertFalse(result.theirsChanged)
    }

    func testAnElementOnlyTheirsAddedIsKeptWithItsAuthor() {
        let added = text("from Ann", down: 500)

        let result = merge(mine: base, theirs: page([words, photo, added], newBy: ann))

        XCTAssertEqual(item(result, added.id), added)
        XCTAssertEqual(author(result, added.id), ann)
        XCTAssertEqual(result.fromTheirs, [added.id])
        XCTAssertTrue(result.theirsChanged)
    }

    func testAnElementOnlyTheirsChangedTakesTheirs() {
        let result = merge(mine: base, theirs: page([moved(words, by: 40), photo]))

        XCTAssertEqual(item(result, words.id), moved(words, by: 40))
        XCTAssertEqual(result.fromTheirs, [words.id])
    }

    func testAnElementOnlyMineChangedTakesMine() {
        let result = merge(mine: page([moved(words, by: 40), photo]), theirs: base)

        XCTAssertEqual(item(result, words.id), moved(words, by: 40))
        XCTAssertEqual(result.fromTheirs, [])
        XCTAssertFalse(result.theirsChanged)
    }

    func testAnElementBothChangedTakesMineTheLaterSaveAndKeepsItsFirstAuthor() {
        let result = merge(mine: page([moved(words, by: 40), photo]), theirs: page([moved(words, by: 90), photo]))

        XCTAssertEqual(item(result, words.id), moved(words, by: 40))
        XCTAssertEqual(result.changedOnBoth, [words.id])
        XCTAssertEqual(author(result, words.id), ann)
        XCTAssertTrue(result.theirsChanged, "the saver is still told Ann changed the page")
    }

    func testAnElementMineDeletedAndTheirsLeftAloneIsDeleted() {
        let result = merge(mine: page([photo]), theirs: base)

        XCTAssertEqual(ids(result), [photo.id])
        XCTAssertFalse(result.theirsChanged)
    }

    func testAnElementMineDeletedAndTheirsChangedComesBackAsTheirs() {
        let result = merge(mine: page([photo]), theirs: page([moved(words, by: 40), photo]))

        XCTAssertEqual(item(result, words.id), moved(words, by: 40), "an edit beats a delete")
        XCTAssertEqual(author(result, words.id), ann)
        XCTAssertEqual(result.restored, [words.id])
    }

    func testAnElementTheirsDeletedAndMineChangedIsKeptAndIsTheSaversNow() {
        let result = merge(mine: page([words, moved(photo, by: 40)]), theirs: page([words]))

        XCTAssertEqual(item(result, photo.id), moved(photo, by: 40), "an edit beats a delete")
        XCTAssertEqual(author(result, photo.id), me, "the server sees it as new: the saver's (api #175)")
        XCTAssertEqual(result.revived, [photo.id])
    }

    func testAnElementBothDeletedIsDeleted() {
        let result = merge(mine: page([words]), theirs: page([words]))

        XCTAssertEqual(ids(result), [words.id])
        XCTAssertEqual(result.doc.authors, [words.id.uuidString: ann])
    }

    // MARK: Around the table

    func testAnElementTheirsDeletedAndMineLeftAloneIsDeleted() {
        let result = merge(mine: base, theirs: page([words]))

        XCTAssertEqual(ids(result), [words.id])
        XCTAssertEqual(result.deletedByTheirs, [photo.id])
        XCTAssertTrue(result.theirsChanged)
    }

    /// Ids are UUIDs, so this should not happen; when it does, mine wins
    /// and the author is the one the server holds for that id.
    func testAnElementBothAddedUnderOneIDTakesMineWithTheirAuthor() {
        let id = UUID()
        let mineAdded = text("mine", down: 500, id: id), theirsAdded = text("theirs", down: 520, id: id)

        let result = merge(mine: page([words, photo, mineAdded], newBy: me),
                           theirs: page([words, photo, theirsAdded], newBy: ann))

        XCTAssertEqual(item(result, id), mineAdded)
        XCTAssertEqual(author(result, id), ann, "the server keeps the author its version has")
        XCTAssertEqual(result.changedOnBoth, [id])
    }

    func testAPageNoOneChangedMergesToItself() {
        let result = merge(mine: base, theirs: base)

        XCTAssertEqual(result.doc, base)
        XCTAssertFalse(result.theirsChanged)
        XCTAssertEqual(result.fieldsFromTheirs, [])
    }

    // MARK: Order and authors

    func testTheMergedElementsGoInZOrderThenID() {
        let low = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!
        let high = UUID(uuidString: "FFFFFFFF-0000-4000-8000-00000000000A")!
        let top = text("top", down: 600, layer: 5), tieHigh = text("b", down: 500, layer: 2, id: high)
        let tieLow = text("a", down: 520, layer: 2, id: low)

        let result = merge(mine: page([top, photo, words, tieHigh], newBy: me),
                           theirs: page([words, tieLow, photo], newBy: ann))

        XCTAssertEqual(ids(result), [words.id, photo.id, tieLow.id, tieHigh.id, top.id])
    }

    func testEveryMergedElementHasOneAuthorAndNoOtherIsNamed() {
        let mineAdded = text("mine", down: 500), theirsAdded = text("theirs", down: 540)
        var mine = page([moved(words, by: 10), mineAdded], newBy: me)
        mine.authors[photo.id.uuidString] = sam  // mine deleted the photo but kept its author
        var theirs = page([words, photo, theirsAdded], newBy: ann)
        theirs.authors[words.id.uuidString] = ann.uppercased()  // as another phone wrote it

        let result = merge(mine: mine, theirs: theirs)

        XCTAssertEqual(Set(result.doc.authors.keys), Set(ids(result).map(\.uuidString)))
        XCTAssertEqual(result.doc.authors, [words.id.uuidString: ann.uppercased(), mineAdded.id.uuidString: me,
                                            theirsAdded.id.uuidString: ann],
                       "the photo mine deleted is gone, and so is its author")
    }

    // MARK: Page fields

    func testAPageFieldOnlyTheirsChangedTakesTheirs() {
        let later = day.addingTimeInterval(86_400)

        let result = merge(mine: page([words, photo]) { $0.pageColorName = "sea" },
                           theirs: page([words, photo]) { $0.memoryDate = later; $0.paper = .grid })

        XCTAssertEqual(result.doc.memory.memoryDate, later)
        XCTAssertEqual(result.doc.memory.paper, .grid)
        XCTAssertEqual(result.doc.memory.pageColorName, "sea", "mine's own change stays")
        XCTAssertEqual(result.fieldsFromTheirs, [.memoryDate, .paper])
    }

    func testAPageFieldBothChangedTakesMine() {
        let result = merge(mine: page([words, photo]) { $0.title = "Lisbon"; $0.paper = .dot },
                           theirs: page([words, photo]) { $0.title = "Lisboa"; $0.paper = .lined })

        XCTAssertEqual(result.doc.memory.title, "Lisbon")
        XCTAssertEqual(result.doc.memory.paper, .dot)
        XCTAssertEqual(result.fieldsFromTheirs, [])
        XCTAssertTrue(result.theirsChanged)
    }

    func testTheTitleAndTheBodyMergeApart() {
        let result = merge(mine: page([words, photo]) { $0.body = "tram 28, then fish" },
                           theirs: page([words, photo]) { $0.title = "Lisbon, May" })

        XCTAssertEqual(result.doc.memory.title, "Lisbon, May")
        XCTAssertEqual(result.doc.memory.body, "tram 28, then fish")
    }

    /// A backdrop painted again from the same prompt keeps its words; the
    /// other side's description must not land on mine's painting.
    func testTheBackdropTravelsWithItsDescription() {
        let painted = { (file: String, summary: String) -> (inout Memory) -> Void in
            { $0.backgroundFileName = file; $0.backgroundSummary = summary }
        }
        let base = page([words, photo], painted("B.jpg", "dusk over the river"))

        let result = merge(mine: page([words, photo], painted("C.jpg", "dusk over the river")),
                           theirs: page([words, photo], painted("D.jpg", "green hills")), base: base)

        XCTAssertEqual(result.doc.memory.backgroundFileName, "C.jpg")
        XCTAssertEqual(result.doc.memory.backgroundSummary, "dusk over the river")
    }

    /// Picking a color takes the painting off (`setPageColor`): theirs's
    /// pick comes through whole when mine left the look alone.
    func testAPageColorTheirsPickedTakesThePaintingOffWithIt() {
        let base = page([words, photo]) { $0.backgroundFileName = "B.jpg"; $0.backgroundSummary = "dusk" }
        let theirs = page([words, photo]) { $0.pageColorName = "sea" }

        let result = merge(mine: base, theirs: theirs, base: base)

        XCTAssertEqual(result.doc.memory.pageColorName, "sea")
        XCTAssertEqual(result.doc.memory.backgroundFileName, "")
        XCTAssertEqual(result.fieldsFromTheirs, [.backdrop, .pageColor])
    }

    func testADateWithinAMillisecondOfBaseIsUnchanged() {
        let result = merge(mine: page([words, photo]) { $0.memoryDate = self.day.addingTimeInterval(0.0004) },
                           theirs: page([words, photo]) { $0.memoryDate = self.day.addingTimeInterval(3600) })

        XCTAssertEqual(result.doc.memory.memoryDate, day.addingTimeInterval(3600), "only theirs changed it")
    }
}
