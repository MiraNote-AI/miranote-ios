import XCTest
@testable import MiraNoteKit

/// ios #358: where the canvas scrolls to show Mira's new words. A card 600
/// page points tall over a page 2000 tall; the receipt covers the card's
/// last 120, and the clear part keeps 16 at its top and bottom -- so with
/// the page at the top the words show clear from 16 down to 464.
final class MiraWordsRevealTests: XCTestCase {
    private let cover: CGFloat = 120

    private func card(at offset: CGFloat) -> CGRect {
        CGRect(x: 0, y: offset, width: 360, height: 600)
    }

    private func block(_ top: CGFloat, _ bottom: CGFloat) -> CGRect {
        CGRect(x: 65, y: top, width: 230, height: bottom - top)
    }

    private func offset(_ blocks: [CGRect], from scroll: CGFloat, pageHeight: CGFloat = 2000) -> CGFloat? {
        MiraWordsReveal.offset(showing: blocks, visible: card(at: scroll), coveredBelow: cover,
                               pageHeight: pageHeight)
    }

    func testWordsAlreadyInTheClearLeaveThePageWhereItIs() {
        XCTAssertNil(offset([block(200, 260)], from: 0))
        XCTAssertNil(offset([block(16, 464)], from: 0), "edge to edge of the clear part")
        XCTAssertNil(offset([block(1000, 1060)], from: 900), "scrolled down, words in view")
    }

    func testWordsBelowTheFoldComeUpJustClearOfTheReceipt() throws {
        let scroll = try XCTUnwrap(offset([block(700, 760)], from: 0))
        // Their foot 16 above the receipt: 760 + 16 + 120 - 600.
        XCTAssertEqual(scroll, 296)
    }

    func testWordsUnderTheReceiptComeUpClearOfIt() throws {
        // On the card, but under the receipt's 480...600.
        let scroll = try XCTUnwrap(offset([block(480, 540)], from: 0))
        XCTAssertEqual(scroll, 76)
        XCTAssertNotNil(offset([block(440, 470)], from: 0), "the 16 above the receipt counts as under it")
    }

    func testSeveralBlocksThatFitAllShow() throws {
        let blocks = [block(500, 560), block(572, 640)]
        let scroll = try XCTUnwrap(offset(blocks, from: 0))
        XCTAssertEqual(scroll, 176, "the lower one's foot 16 above the receipt")
        XCTAssertGreaterThanOrEqual(blocks[0].minY, scroll + 16, "and the upper one still in the clear")
    }

    func testSeveralBlocksThatDoNotFitShowTheFirstOnesTop() throws {
        // 700...1300 is taller than the 448 of clear card.
        let blocks = [block(700, 1000), block(1012, 1300)]
        XCTAssertEqual(try XCTUnwrap(offset(blocks, from: 0)), 684, "the first one's top 16 under the card's")
        // The first one Mira wrote, even where it is not the topmost.
        let upsideDown = [block(1012, 1300), block(700, 1000)]
        XCTAssertEqual(try XCTUnwrap(offset(upsideDown, from: 0)), 996)
    }

    func testOneBlockTallerThanTheClearPartShowsItsTop() throws {
        XCTAssertEqual(try XCTUnwrap(offset([block(900, 1500)], from: 0)), 884)
        XCTAssertEqual(try XCTUnwrap(offset([block(100, 700)], from: 0)), 84,
                       "even when its top already shows: as much of it as fits")
    }

    func testATitleAboveTheCardScrollsUpToIt() throws {
        XCTAssertEqual(try XCTUnwrap(offset([block(36, 96)], from: 800)), 20)
        XCTAssertEqual(try XCTUnwrap(offset([block(8, 68)], from: 800)), 0, "never above the page's top")
    }

    func testThePageEndsWhereItEnds() throws {
        // The page is 900 tall: it scrolls no further than 300.
        XCTAssertEqual(try XCTUnwrap(offset([block(800, 860)], from: 0, pageHeight: 900)), 300)
        XCTAssertNil(offset([block(800, 860)], from: 300, pageHeight: 900), "already as far as it goes")
    }

    func testNoWordsNoScroll() {
        XCTAssertNil(offset([], from: 0), "Revert took them away first")
    }
}

/// ios #358: every landing of Mira's words says which blocks are new, in
/// the order she wrote them, so the canvas can bring them into view.
@MainActor
final class MiraLandedWordsTests: XCTestCase {
    private func page() -> CanvasViewModel {
        let model = CanvasViewModel(memory: Memory(items: [
            CanvasItem(content: .image(ImageRef(displayName: "pier", summary: "A pier.")),
                       position: CGPoint(x: 180, y: 260), size: CGSize(width: 300, height: 200))
        ]))
        model.canvasWidth = 360
        return model
    }

    private func coordinator(_ chat: ScriptedChat) -> MiraCanvasCoordinator {
        MiraCanvasCoordinator(text: ScriptedText(), chat: chat, workingDelay: .milliseconds(1), timeout: .seconds(5))
    }

    private func waitForPhase(_ mira: MiraCanvasCoordinator, _ done: (MiraTurnPhase) -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            if done(mira.phase) { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func waitForReceipt(_ mira: MiraCanvasCoordinator) async {
        await waitForPhase(mira) { if case .receipt = $0 { return true } else { return false } }
    }

    private func newIDs(_ board: CanvasViewModel, since before: [CanvasItem]) -> [CanvasItem.ID] {
        board.items.map(\.id).filter { id in !before.contains { $0.id == id } }
    }

    func testAddTextNamesItsBlocksInTheOrderMiraWroteThem() async {
        var chat = ScriptedChat()
        chat.textAdditions = [
            TextAddition(text: "Morning on the lake", role: .title),
            TextAddition(text: "Mist over the water.", role: .caption, below: "p1")
        ]
        let board = page()
        let before = board.items
        let mira = coordinator(chat)
        mira.ask("put a short poem here", editor: board)
        await waitForReceipt(mira)
        XCTAssertEqual(mira.landedWords.count, 2)
        XCTAssertEqual(mira.landedWords, newIDs(board, since: before))
        XCTAssertEqual(mira.landedWords.compactMap { board.item($0)?.content.textBlock?.text },
                       ["Morning on the lake", "Mist over the water."])
    }

    func testTheChipsTitleAndCaptionNameTheirBlock() async {
        var chat = ScriptedChat()
        chat.reply = "Lake mornings"
        let board = page()
        let mira = coordinator(chat)
        var before = board.items
        mira.askQuickAction("Add soft title", editor: board)
        await waitForReceipt(mira)
        XCTAssertEqual(mira.landedWords, newIDs(board, since: before), "the title")
        XCTAssertEqual(mira.landedWords.count, 1)
        mira.dismiss()

        before = board.items
        mira.ask("Add a caption", editor: board, as: .addCaption(pageNotes: []), appCopy: true)
        await waitForReceipt(mira)
        XCTAssertEqual(mira.landedWords, newIDs(board, since: before), "the caption")
        XCTAssertEqual(mira.landedWords.count, 1)
    }

    func testACreateNoteLandedAsWordsNamesItsBlock() async {
        var chat = ScriptedChat()
        chat.pageDraft = ChatPageDraft(title: "Lake", body: "Mist over the water.")
        let board = page()
        let before = board.items
        let mira = coordinator(chat)
        mira.ask("put a short poem here", editor: board)
        await waitForReceipt(mira)
        XCTAssertEqual(mira.landedWords, newIDs(board, since: before))
        XCTAssertEqual(mira.landedWords.count, 1)
    }

    func testAnEditWithNoNewWordsNamesNone() async {
        var chat = ScriptedChat()
        chat.pageEdits = [ElementChange(handle: "p1", x: 20, y: 24)]
        let board = page()
        let mira = coordinator(chat)
        mira.ask("move it up", editor: board)
        await waitForReceipt(mira)
        XCTAssertEqual(mira.landedWords, [], "nothing new to bring into view")
    }
}

private extension CanvasItem.Content {
    var textBlock: TextBlock? {
        if case .text(let block) = self { return block }
        return nil
    }
}
