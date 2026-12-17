import XCTest
@testable import MiraNoteKit

/// ios #340: route 13 on the fake server refuses what api #175 refuses,
/// for pages made together and own pages: who may save (`_check_can_edit`,
/// `ADD_PAGE`), the mode a page keeps, and each element's author
/// (`check_authors`).
final class FakeTogetherSaveTests: FakeTogetherCase {
    // MARK: Who may save

    func testAnEditorMayNotSaveAnotherPersonsOwnPage() async throws {
        let page = UUID(), photo = text("Tram 28")
        try await put(page, as: ann, base: 0, mode: .own, doc([photo], authors: [ann]))

        let reason = await refusal(page, as: sam, base: 1, mode: .own, doc([photo], authors: [ann]))

        XCTAssertEqual(reason, .forbiddenRole, "only its author edits an own page")
        XCTAssertEqual(stored(page)?.version, 1)
    }

    func testTheOwnerMayNotSaveAnotherPersonsOwnPage() async throws {
        let page = UUID(), words = text("Pasteis")
        try await put(page, as: sam, base: 0, mode: .own, doc([words], authors: [sam]))

        let reason = await refusal(page, as: ann, base: 1, mode: .own, doc([words], authors: [sam]))

        XCTAssertEqual(reason, .forbiddenRole, "the owner deletes any page, but edits only their own")
    }

    func testTheAuthorStillSavesTheirOwnPage() async throws {
        let page = UUID(), words = text("Pasteis")
        try await put(page, as: sam, base: 0, mode: .own, doc([words], authors: [sam]))

        let saved = try await put(page, as: sam, base: 1, mode: .own, doc([words, text("and coffee")],
                                                                        authors: [sam, sam]))

        XCTAssertEqual(saved.version, 2)
    }

    func testAnyEditorSavesAPageMadeTogether() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])
        let added = text("Sam was here", top: 200)

        let saved = try await put(page, as: sam, base: 1, doc(items + [added], authors: [ann, sam]))

        XCTAssertEqual(saved.version, 2)
        XCTAssertEqual(stored(page)?.authorID, ann, "the page stays its creator's")
    }

    func testAViewerMayNotSaveAPageMadeTogether() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])

        let reason = await refusal(page, as: kim, base: 1, doc(items + [text("Kim")], authors: [ann, kim]))

        XCTAssertEqual(reason, .forbiddenRole)
    }

    func testAViewerMayNotStartAPageMadeTogether() async {
        let words = text("Kim's page")

        let reason = await refusal(UUID(), as: kim, base: 0, doc([words], authors: [kim]))

        XCTAssertEqual(reason, .forbiddenRole, "starting a page takes ADD_PAGE")
    }

    func testAPageKeepsTheModeItWasFirstSavedWith() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])

        let reason = await refusal(page, as: ann, base: 1, mode: .own, doc(items, authors: [ann]))

        XCTAssertEqual(reason, .other("mode_mismatch"))
        XCTAssertEqual(stored(page)?.mode, .together)
    }

    // MARK: Authors on a page made together

    func testAnElementTheStoredPageHasKeepsItsAuthor() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])

        let reason = await refusal(page, as: sam, base: 1, doc(items, authors: [sam]))

        XCTAssertEqual(reason, .authorMismatch, "Sam moved Ann's words; they stay Ann's")
        XCTAssertEqual(storedAuthors(page), [items[0].id.uuidString: ann])
    }

    func testANewElementIsTheSavers() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])

        let reason = await refusal(page, as: sam, base: 1, doc(items + [text("Sam's")], authors: [ann, ann]))

        XCTAssertEqual(reason, .authorMismatch, "what Sam adds is Sam's")
    }

    func testAnElementBroughtBackAfterAnotherSaveDeletedItIsTheSavers() async throws {
        let (page, items) = try await together(by: ann, elements: [ann, sam])
        try await put(page, as: ann, base: 2, doc([items[0]], authors: [ann]))

        let asBefore = await refusal(page, as: kai, base: 3, doc(items, authors: [ann, sam]))
        let asKais = try await put(page, as: kai, base: 3, doc(items, authors: [ann, kai]))

        XCTAssertEqual(asBefore, .authorMismatch, "the server sees Sam's old element as new")
        XCTAssertEqual(asKais.version, 4)
        XCTAssertEqual(storedAuthors(page)[items[1].id.uuidString], kai)
    }

    func testStartingAPageMadeTogetherEveryElementIsTheCreators() async {
        let words = text("Ann's words")

        let reason = await refusal(UUID(), as: sam, base: 0, doc([words], authors: [ann]))

        XCTAssertEqual(reason, .authorMismatch)
    }

    func testAuthorsNameEveryElementAndNoOther() async throws {
        let (page, items) = try await together(by: ann, elements: [ann])
        var missing = doc(items + [text("Sam's")], authors: [ann])
        missing.authors = [items[0].id.uuidString: ann]
        var extra = doc(items, authors: [ann])
        extra.authors[UUID().uuidString] = sam

        let withoutOne = await refusal(page, as: sam, base: 1, missing)
        let withAnOther = await refusal(page, as: sam, base: 1, extra)

        XCTAssertEqual(withoutOne, .authorMismatch)
        XCTAssertEqual(withAnOther, .authorMismatch)
    }

    func testAnOwnPageIsAllItsAuthorsAsBefore() async {
        let words = text("Ann's words")

        let reason = await refusal(UUID(), as: ann, base: 0, mode: .own, doc([words], authors: [sam]))

        XCTAssertEqual(reason, .authorMismatch)
    }
}
