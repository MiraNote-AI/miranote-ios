import XCTest
@testable import MiraNoteKit

/// ios #166: a typed ask for NEW words goes to Mira (a canvas turn), so she
/// sees "poem", the title's own words, "under the photo" and the language
/// the user wrote in. The phrasings are the phase-1 router table (c1-c8,
/// r01-r18); Chinese is escaped, as committed source stays ASCII. The fast
/// local title path stays for the app's own chips only.
@MainActor
final class MiraWordAskRouteTests: XCTestCase {
    /// The phase-1 synthetic page: a paragraph, a photo, a time note.
    private func page() -> CanvasViewModel {
        let model = CanvasViewModel(memory: Memory(items: [
            CanvasItem(
                content: .text(TextBlock(text: "We rented a small cabin and rowed out every morning.", pointSize: 17)),
                position: CGPoint(x: 180, y: 90), size: CGSize(width: 320, height: 84)
            ),
            CanvasItem(
                content: .image(ImageRef(displayName: "pier", summary: "A wooden pier on a calm lake at sunrise.")),
                position: CGPoint(x: 180, y: 260), size: CGSize(width: 300, height: 200)
            ),
            CanvasItem(
                content: .text(TextBlock(text: "Saturday, 7am", pointSize: 13)),
                position: CGPoint(x: 120, y: 390), size: CGSize(width: 160, height: 30)
            )
        ]))
        model.canvasWidth = 360
        return model
    }

    private func assertGoesToMira(_ ask: String, line: UInt = #line) {
        let intent = MiraIntent.classify(ask, editor: page())
        guard case .canvasTurn(let words, _, _) = intent else {
            return XCTFail("\"\(ask)\" should go to Mira, got \(intent)", line: line)
        }
        XCTAssertEqual(words, ask, "Mira reads the user's own words", line: line)
    }

    // MARK: c1-c8, the canvas requests

    func testC1FewLinesUnderThePhoto() { assertGoesToMira("write a few lines about this trip under the photo") }
    // bang-wo zai zhe-ye xie yi-duan hua
    func testC2WriteAPassageOnThisPage() {
        assertGoesToMira("\u{5E2E}\u{6211}\u{5728}\u{8FD9}\u{9875}\u{5199}\u{4E00}\u{6BB5}\u{8BDD}")
    }
    func testC3AddATitle() { assertGoesToMira("add a title") }
    func testC4CaptionForThisPhoto() { assertGoesToMira("write a caption for this photo") }
    func testC5ShortPoem() { assertGoesToMira("put a short poem here") }
    // gei zhe-ye jia ge biaoti
    func testC6ChineseTitle() { assertGoesToMira("\u{7ED9}\u{8FD9}\u{9875}\u{52A0}\u{4E2A}\u{6807}\u{9898}") }
    // zai zhaopian xiamian xie yi-ju hua
    func testC7ChineseSentenceUnderThePhoto() {
        assertGoesToMira("\u{5728}\u{7167}\u{7247}\u{4E0B}\u{9762}\u{5199}\u{4E00}\u{53E5}\u{8BDD}")
    }
    func testC8SentenceAbout() { assertGoesToMira("add a sentence about how calm the morning was") }

    // MARK: r01-r18, router-only phrasings

    func testR01Heading() { assertGoesToMira("add a heading") }
    func testR02ShortStory() { assertGoesToMira("write a short story about this day") }
    func testR03FewSentences() { assertGoesToMira("Write me a few sentences about the lake") }
    /// "think" holds "ink": it recoloured the text.
    func testR04ThinkIsNotInk() { assertGoesToMira("write what I think about this weekend") }
    /// "important" holds "tan": it recoloured the text.
    func testR05ImportantIsNotTan() { assertGoesToMira("add a line saying this trip was important to me") }
    /// "add" plus "photo" made a photo restyle painted with the sentence.
    func testR06TextUnderThePhotoIsNotARestyle() { assertGoesToMira("add some text under the photo") }
    func testR07TitleThatSays() { assertGoesToMira("add a title that says Lake Days") }
    func testR08SummarizeInOneLine() { assertGoesToMira("summarize this page in one line") }
    func testR09WriteSomething() { assertGoesToMira("can you write something for this page") }
    func testR10CaptionUnderThePicture() { assertGoesToMira("add a caption under the picture") }
    // xie shou xiao shi
    func testR11ShortPoem() { assertGoesToMira("\u{5199}\u{9996}\u{5C0F}\u{8BD7}") }
    // jia ge biaoti
    func testR12Title() { assertGoesToMira("\u{52A0}\u{4E2A}\u{6807}\u{9898}") }
    // jia yi-ju hua
    func testR13ASentence() { assertGoesToMira("\u{52A0}\u{4E00}\u{53E5}\u{8BDD}") }
    // pei yi-ju wenan
    func testR14ALine() { assertGoesToMira("\u{914D}\u{4E00}\u{53E5}\u{6587}\u{6848}") }
    // xie ji-ju hua
    func testR15AFewSentences() { assertGoesToMira("\u{5199}\u{51E0}\u{53E5}\u{8BDD}") }
    /// "gei" plus "zhaopian" made a photo restyle: gei zhaopian pei ge wenzi.
    func testR16WordsWithThePhotoIsNotARestyle() {
        assertGoesToMira("\u{7ED9}\u{7167}\u{7247}\u{914D}\u{4E2A}\u{6587}\u{5B57}")
    }
    // bang-wo xie dian shenme
    func testR17WriteSomething() { assertGoesToMira("\u{5E2E}\u{6211}\u{5199}\u{70B9}\u{4EC0}\u{4E48}") }
    // zai xiamian jia yi-duan miaoshu
    func testR18ADescriptionBelow() {
        assertGoesToMira("\u{5728}\u{4E0B}\u{9762}\u{52A0}\u{4E00}\u{6BB5}\u{63CF}\u{8FF0}")
    }

    // MARK: The fixes keep what the cues are for

    func testAColourNamedAsAWordStillRecolours() {
        for (ask, colour) in [("make the text green", "forest"), ("make the words ink", "ink"),
                              ("turn it tan", "tan"), ("make the text grey", "textSecondary")] {
            guard case .recolorText(_, let name) = MiraIntent.classify(ask, editor: page()) else {
                XCTFail("\"\(ask)\" should recolour the text"); continue
            }
            XCTAssertEqual(name, colour, ask)
        }
    }

    func testAPhotoEditWithoutWordsIsStillAPhotoEdit() {
        guard case .editPhoto = MiraIntent.classify("make the photo feel like autumn", editor: page()) else {
            return XCTFail("a photo restyle with no words in it stays a photo edit")
        }
    }

    // MARK: The app's own chips keep the fast path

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

    /// The fast path is a journal-mode request (the page as notes, no page
    /// map) whose answer lands as a 30 pt title.
    private func assertChipWritesATitle(
        _ run: (MiraCanvasCoordinator, CanvasViewModel) -> Void, line: UInt = #line
    ) async {
        var chat = ScriptedChat()
        chat.reply = "Lake mornings"
        let board = page()
        let mira = coordinator(chat)
        run(mira, board)
        await waitForReceipt(mira)
        let pages = await chat.recorder.pages
        let notes = await chat.recorder.notes
        XCTAssertEqual(pages.count, 1, line: line)
        XCTAssertNil(pages.first ?? nil, "the chip's fast path sends no page map", line: line)
        XCTAssertFalse(notes.first?.isEmpty ?? true, "the page rides along as notes", line: line)
        let title = board.items.first {
            if case .text(let block) = $0.content { return block.text == "Lake mornings" }
            return false
        }
        guard case .text(let block)? = title?.content else {
            return XCTFail("the chip's title landed", line: line)
        }
        XCTAssertEqual(block.pointSize, 30, line: line)
    }

    func testTheQuickActionTitleChipTakesTheFastPath() async {
        await assertChipWritesATitle { mira, board in mira.askQuickAction("Add soft title", editor: board) }
    }

    func testTheSuggestionTitleChipTakesTheFastPath() async {
        await assertChipWritesATitle { mira, board in mira.askSuggestion("Add a soft title", editor: board) }
    }

    func testTheSameWordsTypedGoToMira() async {
        var chat = ScriptedChat()
        chat.reply = "Here is one."
        let board = page()
        let mira = coordinator(chat)
        mira.ask("Add a soft title", editor: board)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline, mira.isWorking || mira.phase == .idle {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let pages = await chat.recorder.pages
        XCTAssertNotNil(pages.first ?? nil, "typed, the words are a canvas turn with the page map")
    }
}
