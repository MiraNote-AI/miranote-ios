import XCTest
@testable import MiraNoteKit

/// ios #358, item 2: an ask for NEW words that carries a transform cue
/// ("write a softer caption", "write a shorter title") goes to Mira, who
/// writes a new block with add_text. With a text block selected, the
/// transform rewrites that block, as before. Asks that change the words
/// already there keep the transform path. Chinese has no transform cues,
/// so its asks reach Mira already; they are pinned here. Chinese is
/// escaped, as committed source stays ASCII.
@MainActor
final class MiraWordAskCueTests: XCTestCase {
    private enum Selection {
        case nothing
        /// "Saturday, 7am": the shortest block, so only a selection picks it.
        case note
        case photo
        /// A text block with no words yet, as the Text tool leaves it.
        case blankText
    }

    private enum Target: Equatable {
        /// The longest block: the fallback's pick when nothing is selected.
        case paragraph
        case note
    }

    private enum Route: Equatable {
        case mira
        case transform(TextTransformMode, Target)
        case clarifyNoText
        case photoFilter(String)
        case clarifyPhoto
        case other(String)
    }

    private struct Board {
        let model: CanvasViewModel
        let paragraph: CanvasItem.ID
        let note: CanvasItem.ID
    }

    /// The phase-1 synthetic page: a paragraph, a photo, a time note.
    private func page(selecting selection: Selection = .nothing, photo withPhoto: Bool = true) -> Board {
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
        let blank = CanvasItem(
            content: .text(TextBlock(text: "", pointSize: 21)),
            position: CGPoint(x: 180, y: 470), size: CGSize(width: 230, height: 40)
        )
        var items = withPhoto ? [paragraph, photo, note] : [paragraph, note]
        if selection == .blankText { items.append(blank) }
        let model = CanvasViewModel(memory: Memory(items: items))
        model.canvasWidth = 360
        switch selection {
        case .nothing: break
        case .note: model.selectedItemID = note.id
        case .photo: model.selectedItemID = photo.id
        case .blankText: model.selectedItemID = blank.id
        }
        return Board(model: model, paragraph: paragraph.id, note: note.id)
    }

    private func emptyPage() -> CanvasViewModel {
        let model = CanvasViewModel(memory: Memory(items: []))
        model.canvasWidth = 360
        return model
    }

    private func route(_ ask: String, on editor: CanvasViewModel, board: Board? = nil, chip: Bool = false) -> Route {
        switch MiraIntent.classify(ask, editor: editor, chip: chip) {
        case .canvasTurn(let words, _, _):
            return words == ask ? .mira : .other("canvasTurn with other words: \(words)")
        case .transformText(let id, _, let mode):
            if id == board?.paragraph { return .transform(mode, .paragraph) }
            if id == board?.note { return .transform(mode, .note) }
            return .other("transformText of another block")
        case .clarifyNoText:
            return .clarifyNoText
        case .applyFilter(_, let name):
            return .photoFilter(name)
        case .clarifyPhoto:
            return .clarifyPhoto
        case let other:
            return .other("\(other)")
        }
    }

    private func assertRoutes(
        _ table: [(String, Route)], on makePage: () -> Board, line: UInt = #line
    ) {
        for (ask, expected) in table {
            let board = makePage()
            XCTAssertEqual(route(ask, on: board.model, board: board), expected, "\"\(ask)\"", line: line)
        }
    }

    // MARK: The table

    /// Asks for new words: a verb for writing and a noun for words that
    /// the page does not have yet. The mode is the cue's, which a selected
    /// block still gets.
    private let wordAsks: [(String, TextTransformMode)] = [
        ("write a softer caption", .polish),
        ("write a shorter title", .shorten),
        ("add a longer paragraph about the lake", .expand),
        ("write a cleaner title for this page", .clean),
        ("give me a shorter title", .shorten),
        ("compose a softer poem for this page", .polish),
        ("add a longer note about the cabin", .expand),
        ("Write some softer words about the morning", .polish),
        ("make me a softer caption", .polish),
        ("draft a shorter title", .shorten),
        ("suggest a shorter title", .shorten),
        ("I need a shorter title", .shorten),
        ("create a softer caption", .polish)
    ]

    /// Asks that change the words already there. From "write the title
    /// shorter" on, they have a verb for writing (or "make"), but name
    /// words the page has.
    private let changeAsks: [(String, TextTransformMode)] = [
        ("make the caption softer", .polish),
        ("make it shorter", .shorten),
        ("shorten this", .shorten),
        ("polish the text", .polish),
        ("tighten the title", .clean),
        ("rewrite this to be shorter", .shorten),
        ("can you expand this paragraph", .expand),
        ("write the title shorter", .shorten),
        ("put the caption in a softer tone", .polish),
        ("add more to the text to make it longer", .expand),
        ("I need the title shorter", .shorten),
        ("make the title shorter", .shorten)
    ]

    /// xie yi-ge duan-yi-dian de biaoti; pei yi-ju wenrou-dian de wenzi;
    /// ba zhe-duan gai duan-yi-dian.
    private let chineseAsks = [
        "\u{5199}\u{4E00}\u{4E2A}\u{77ED}\u{4E00}\u{70B9}\u{7684}\u{6807}\u{9898}",
        "\u{914D}\u{4E00}\u{53E5}\u{6E29}\u{67D4}\u{70B9}\u{7684}\u{6587}\u{5B57}",
        "\u{628A}\u{8FD9}\u{6BB5}\u{6539}\u{77ED}\u{4E00}\u{70B9}"
    ]

    // MARK: Asks for new words

    func testWithNothingSelectedAWordAskGoesToMira() {
        assertRoutes(wordAsks.map { ($0.0, .mira) }, on: { page() })
    }

    /// Selection is what names the words a cue means: only a text block
    /// with words in it counts.
    func testASelectedPhotoOrBlankBlockIsNotAWordToRewrite() {
        assertRoutes(wordAsks.map { ($0.0, .mira) }, on: { page(selecting: .photo) })
        assertRoutes(wordAsks.map { ($0.0, .mira) }, on: { page(selecting: .blankText) })
    }

    func testOnAnEmptyPageAWordAskGoesToMira() {
        for (ask, _) in wordAsks {
            XCTAssertEqual(route(ask, on: emptyPage()), .mira, "\"\(ask)\"")
        }
    }

    func testWithATextBlockSelectedAWordAskRewritesIt() {
        assertRoutes(wordAsks.map { ($0.0, .transform($0.1, .note)) }, on: { page(selecting: .note) })
    }

    // MARK: Asks that change the words already there

    func testWithNothingSelectedAChangeAskRewritesTheLongestBlock() {
        assertRoutes(changeAsks.map { ($0.0, .transform($0.1, .paragraph)) }, on: { page() })
    }

    func testWithATextBlockSelectedAChangeAskRewritesIt() {
        assertRoutes(changeAsks.map { ($0.0, .transform($0.1, .note)) }, on: { page(selecting: .note) })
    }

    func testOnAnEmptyPageAChangeAskAsksWhichText() {
        for (ask, _) in changeAsks {
            XCTAssertEqual(route(ask, on: emptyPage()), .clarifyNoText, "\"\(ask)\"")
        }
    }

    // MARK: Chinese has no transform cues

    func testChineseAsksGoToMiraSelectedOrNot() {
        let table = chineseAsks.map { ($0, Route.mira) }
        assertRoutes(table, on: { page() })
        assertRoutes(table, on: { page(selecting: .note) })
        for ask in chineseAsks {
            XCTAssertEqual(route(ask, on: emptyPage()), .mira, "\"\(ask)\"")
        }
    }

    // MARK: "warmer"

    /// "warmer" is a cue like the rest, where the photo filter does not
    /// claim it first (MiraWarmerCueTests has the filter's side).
    func testWithNoPhotoAWarmerWordAskGoesToMira() {
        assertRoutes([("put a warmer quote at the top", .mira)], on: { page(photo: false) })
        assertRoutes([("put a warmer quote at the top", .transform(.polish, .note))],
                     on: { page(selecting: .note, photo: false) })
    }

    // MARK: The chips route as before

    func testTheWarmerChipStillPolishes() {
        let board = page(photo: false)
        XCTAssertEqual(route("Make the text warmer", on: board.model, board: board, chip: true),
                       .transform(.polish, .paragraph))
        let selected = page(selecting: .note, photo: false)
        XCTAssertEqual(route("Make the text warmer", on: selected.model, board: selected, chip: true),
                       .transform(.polish, .note))
    }

    // MARK: End to end, through the coordinator

    private func coordinator(_ chat: ScriptedChat) -> MiraCanvasCoordinator {
        MiraCanvasCoordinator(text: ScriptedText(), chat: chat, workingDelay: .milliseconds(1), timeout: .seconds(5))
    }

    private func waitForReceipt(_ mira: MiraCanvasCoordinator) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            if case .receipt = mira.phase { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func texts(_ model: CanvasViewModel) -> [String] {
        model.items.compactMap {
            if case .text(let block) = $0.content { return block.text }
            return nil
        }
    }

    /// The acceptance: "write a softer caption" reaches Mira, and her
    /// add_text lands a new block; the page's own words stay as they were.
    func testAWordAskLandsANewBlockAndChangesNoOtherWords() async {
        for ask in ["write a softer caption", "write a shorter title"] {
            var chat = ScriptedChat()
            chat.reply = "Here it is."
            chat.textAdditions = [TextAddition(text: "Mist, and the oars.", role: .caption, below: "p1")]
            let board = page()
            let before = texts(board.model)
            let mira = coordinator(chat)
            mira.ask(ask, editor: board.model)
            await waitForReceipt(mira)

            let pages = await chat.recorder.pages
            XCTAssertEqual(pages.count, 1, ask)
            XCTAssertNotNil(pages.first ?? nil, "\(ask): a canvas turn, with the page map")
            XCTAssertEqual(board.model.items.count, 4, "\(ask): one new block")
            XCTAssertEqual(texts(board.model).filter { before.contains($0) }, before,
                           "\(ask): the page's own words are unchanged")
            XCTAssertTrue(texts(board.model).contains("Mist, and the oars."), ask)
        }
    }

    /// With the note selected, the same ask rewrites it; Mira is not asked.
    func testWithTheNoteSelectedTheAskRewritesTheNote() async {
        let chat = ScriptedChat()
        let board = page(selecting: .note)
        let mira = coordinator(chat)
        mira.ask("write a softer caption", editor: board.model)
        await waitForReceipt(mira)

        let pages = await chat.recorder.pages
        XCTAssertTrue(pages.isEmpty, "no chat turn")
        XCTAssertEqual(board.model.items.count, 3)
        XCTAssertEqual(texts(board.model), [
            "We rented a small cabin and rowed out every morning.", "[polish] Saturday, 7am"
        ])
    }
}
