import XCTest
@testable import MiraNoteKit

/// ios #358: "warmer" is the photo filter's cue, and it runs before any
/// text cue. An ask that names words now keeps it off the photo: the
/// "Make text warmer" chip warmed the only photo on the page instead of
/// polishing the text, and "add a warmer line under the photo" never
/// reached Mira. The filter's own phrasings are unchanged.
@MainActor
final class MiraWarmerCueTests: XCTestCase {
    private enum Route: Equatable {
        case mira
        case polishParagraph
        case polishNote
        case photoFilter(String)
        case photoFrame(String)
        /// The free photo edit: an AI restyle with the user's words.
        case photoRestyle
        case clarifyPhoto
        case other(String)
    }

    private struct Board {
        let model: CanvasViewModel
        let paragraph: CanvasItem.ID
        let note: CanvasItem.ID
        let photo: CanvasItem.ID
    }

    /// The phase-1 synthetic page: a paragraph, a photo, and a time note
    /// under the photo (its caption). `photo: false` leaves the photo out.
    private func page(photo withPhoto: Bool, selectingTheNote: Bool = false) -> Board {
        let paragraph = CanvasItem(
            content: .text(TextBlock(text: "We rented a small cabin and rowed out every morning.", pointSize: 17)),
            position: CGPoint(x: 180, y: 90), size: CGSize(width: 320, height: 84)
        )
        let photo = CanvasItem(
            content: .image(ImageRef(displayName: "pier", summary: "A wooden pier on a calm lake at sunrise.")),
            position: CGPoint(x: 180, y: 260), size: CGSize(width: 300, height: 200)
        )
        let note = CanvasItem(
            content: .text(TextBlock(text: "Saturday, 7am", pointSize: 13)),
            position: CGPoint(x: 120, y: 390), size: CGSize(width: 160, height: 30)
        )
        let model = CanvasViewModel(memory: Memory(items: withPhoto ? [paragraph, photo, note] : [paragraph, note]))
        model.canvasWidth = 360
        if selectingTheNote { model.selectedItemID = note.id }
        return Board(model: model, paragraph: paragraph.id, note: note.id, photo: photo.id)
    }

    private func route(_ ask: String, on board: Board, chip: Bool = false) -> Route {
        switch MiraIntent.classify(ask, editor: board.model, chip: chip) {
        case .canvasTurn(let words, _, _):
            return words == ask ? .mira : .other("canvasTurn with other words: \(words)")
        case .transformText(let id, _, .polish) where id == board.paragraph:
            return .polishParagraph
        case .transformText(let id, _, .polish) where id == board.note:
            return .polishNote
        case .applyFilter(let id, let name) where id == board.photo:
            return .photoFilter(name)
        case .applyFrame(let id, let name) where id == board.photo:
            return .photoFrame(name)
        case .editPhoto(let id, _, _) where id == board.photo:
            return .photoRestyle
        case .clarifyPhoto:
            return .clarifyPhoto
        case let other:
            return .other("\(other)")
        }
    }

    private struct Row {
        let ask: String
        var chip = false
        let onePhoto: Route
        let noPhoto: Route
    }

    private let table: [Row] = [
        // Asks that name words: the words win. The first is the chip's.
        Row(ask: "Make the text warmer", chip: true, onePhoto: .polishParagraph, noPhoto: .polishParagraph),
        Row(ask: "make the text warmer", onePhoto: .polishParagraph, noPhoto: .polishParagraph),
        Row(ask: "add a warmer line under the photo", onePhoto: .mira, noPhoto: .mira),
        Row(ask: "make the photo caption warmer", onePhoto: .polishParagraph, noPhoto: .polishParagraph),
        // The filter's own phrasings: unchanged.
        Row(ask: "make the photo warmer", onePhoto: .photoFilter("warm"), noPhoto: .clarifyPhoto),
        Row(ask: "make it warmer", onePhoto: .photoFilter("warm"), noPhoto: .polishParagraph),
        Row(ask: "warm up the photo", onePhoto: .mira, noPhoto: .mira),
        Row(ask: "make the photo black and white", onePhoto: .photoFilter("bw"), noPhoto: .clarifyPhoto),
        Row(ask: "give the photo a polaroid frame", onePhoto: .photoFrame("polaroid"), noPhoto: .clarifyPhoto)
    ]

    func testWithOnePhotoOnThePage() {
        for row in table {
            XCTAssertEqual(route(row.ask, on: page(photo: true), chip: row.chip), row.onePhoto,
                           "\"\(row.ask)\" chip: \(row.chip)")
        }
    }

    func testWithNoPhotoOnThePage() {
        for row in table {
            XCTAssertEqual(route(row.ask, on: page(photo: false), chip: row.chip), row.noPhoto,
                           "\"\(row.ask)\" chip: \(row.chip)")
        }
    }

    /// The kinds of words a word ask names (title, quote, poem, ...) keep the
    /// filter off too; the free photo edit's guard keeps its own list, so a
    /// photo ask that also names a title is a restyle rather than the filter.
    private let wordAskNounRows: [Row] = [
        Row(ask: "write a warmer title", onePhoto: .mira, noPhoto: .mira),
        Row(ask: "put a warmer quote at the top", onePhoto: .mira, noPhoto: .mira),
        Row(ask: "make the title warmer", onePhoto: .polishParagraph, noPhoto: .polishParagraph),
        Row(ask: "make the photo warmer next to the title", onePhoto: .photoRestyle, noPhoto: .clarifyPhoto)
    ]

    func testTheWordAsksNounsKeepTheFilterOff() {
        for row in wordAskNounRows {
            XCTAssertEqual(route(row.ask, on: page(photo: true)), row.onePhoto, "\"\(row.ask)\", one photo")
            XCTAssertEqual(route(row.ask, on: page(photo: false)), row.noPhoto, "\"\(row.ask)\", no photo")
        }
    }

    /// "polish the caption": with the caption selected, it is the one polished.
    func testWithTheCaptionSelectedItsWordsArePolished() {
        XCTAssertEqual(route("make the photo caption warmer", on: page(photo: true, selectingTheNote: true)),
                       .polishNote)
    }

    /// The chip end to end, as the canvas chat's "Make text warmer" sends it.
    func testTheWarmerChipPolishesTheTextAndLeavesThePhoto() async throws {
        let board = page(photo: true)
        let mira = MiraCanvasCoordinator(
            text: ScriptedText(), chat: ScriptedChat(), workingDelay: .milliseconds(1), timeout: .seconds(5)
        )
        mira.askQuickAction("Make text warmer", editor: board.model)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            if case .receipt = mira.phase { break }
            try? await Task.sleep(for: .milliseconds(10))
        }

        guard case .text(let block)? = board.model.item(board.paragraph)?.content else {
            return XCTFail("the paragraph is still there")
        }
        XCTAssertEqual(block.text, "[polish] We rented a small cabin and rowed out every morning.")
        guard case .image(let ref)? = board.model.item(board.photo)?.content else {
            return XCTFail("the photo is still there")
        }
        XCTAssertEqual(ref.filterName, "", "the photo keeps its look")
        XCTAssertEqual(mira.phase, .receipt(MiraReceipt(
            changed: "Polished the text.", kept: "Layout, photos, and everything else stayed put.")))
    }
}
