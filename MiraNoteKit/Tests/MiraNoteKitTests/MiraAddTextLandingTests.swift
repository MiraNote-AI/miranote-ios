import XCTest
@testable import MiraNoteKit

/// ios #166: Mira's `add_text` lands her words on the page the user is
/// editing -- a title on top, words under the element the user named, or
/// where the Text tool puts a new block -- as one undo step behind a
/// receipt with Revert. Driven end to end: the canned server reply goes
/// through `LiveChatService`'s decoding into the coordinator.
@MainActor
final class MiraAddTextLandingTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: The page and the turn

    /// The phase-1 synthetic page, on the app's 360 page: a paragraph (t1,
    /// top 48, bottom 132), a photo (p1, top 160, bottom 360) and a time
    /// note under it (t2, top 375, bottom 405).
    private func page() -> CanvasViewModel {
        let model = CanvasViewModel(memory: Memory(items: [
            CanvasItem(
                content: .text(TextBlock(text: "We rented a small cabin and rowed out every morning.", pointSize: 17)),
                position: CGPoint(x: 180, y: 90), size: CGSize(width: 320, height: 84), zIndex: 1
            ),
            CanvasItem(
                content: .image(ImageRef(displayName: "pier", summary: "A wooden pier on a calm lake at sunrise.")),
                position: CGPoint(x: 180, y: 260), size: CGSize(width: 300, height: 200), zIndex: 2
            ),
            CanvasItem(
                content: .text(TextBlock(text: "Saturday, 7am", pointSize: 13)),
                position: CGPoint(x: 120, y: 390), size: CGSize(width: 160, height: 30), zIndex: 3
            )
        ]))
        model.canvasWidth = 360
        return model
    }

    /// The last request body, written on the loading thread.
    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var body: [String: Any] = [:]
        var value: [String: Any] {
            get { lock.withLock { body } }
            set { lock.withLock { body = newValue } }
        }
    }

    private let lastRequest = Sent()
    private var sent: [String: Any] { lastRequest.value }

    /// The server answers `trace` (tool_trace entries, as JSON) after
    /// `delay` seconds, and the request body is kept in `sent`.
    private func serve(_ trace: String, delay: TimeInterval = 0) {
        let kept = lastRequest
        StubURLProtocol.handler = { request in
            let body = (try? JSONSerialization.jsonObject(with: request.capturedBody ?? Data())) as? [String: Any]
            kept.value = body ?? [:]
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let json = #"{"session_id":"s1","reply":"There, a few words for it.","tool_trace":["# + trace + "]}"
            return (response, Data(json.utf8))
        }
    }

    private func coordinator() -> MiraCanvasCoordinator {
        let chat = LiveChatService(
            baseURL: URL(string: "http://localhost:8003")!,
            client: HTTPClient(session: StubURLProtocol.makeSession())
        )
        return MiraCanvasCoordinator(
            text: ScriptedText(), chat: chat, workingDelay: .milliseconds(1), timeout: .seconds(5)
        )
    }

    private func settle(_ mira: MiraCanvasCoordinator) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        try? await Task.sleep(for: .milliseconds(20))
        while ContinuousClock.now < deadline {
            if !mira.isWorking, mira.phase != .idle { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: The flag

    func testACanvasTurnSaysTheAppLandsAddText() async {
        serve("")
        let mira = coordinator()
        mira.ask("put a short poem here", editor: page())
        await settle(mira)
        let page = sent["page"] as? [String: Any]
        XCTAssertNotNil(page, "a canvas turn")
        XCTAssertEqual(page?["can"] as? [String], ["add_text"])
    }

    // MARK: Under the element the user named

    func testWordsBelowAPhotoLandUnderItAndWhatIsBelowSlidesDown() async throws {
        let words = "Mist over the water, oars at rest."
        serve(#"{"name":"add_text","args":{"text":"\#(words)","role":"caption","below":"p1"}}"#)
        let board = page()
        let before = board.items
        let mira = coordinator()
        // zai zhaopian xiamian xie yi-ju hua: write a sentence under the photo.
        mira.ask("\u{5728}\u{7167}\u{7247}\u{4E0B}\u{9762}\u{5199}\u{4E00}\u{53E5}\u{8BDD}", editor: board)
        await settle(mira)

        let new = try XCTUnwrap(added(board, since: before).first, "the words landed")
        XCTAssertEqual(added(board, since: before).count, 1)
        XCTAssertEqual(block(new)?.text, words)
        XCTAssertEqual(block(new)?.pointSize, 15, "a caption is 15 pt")
        XCTAssertEqual(block(new)?.colorName, "ink")
        // Centred under the photo, 12 below it, the photo's width (>= 230).
        XCTAssertEqual(new.position.x, 180, accuracy: 0.5)
        XCTAssertEqual(new.size.width, 300, accuracy: 0.5)
        XCTAssertEqual(top(new), 372, accuracy: 0.5)
        XCTAssertEqual(new.size.height, height(words, 15, 300), accuracy: 0.5, "measured, not a fixed 60")
        // The time note under the photo slides down clear of the words.
        let note = item(board, before[2].id)
        XCTAssertEqual(top(note), bottom(new) + 12, accuracy: 0.5)
        XCTAssertEqual(note.position.x, 120, accuracy: 0.5, "a slide, never a move sideways")
        XCTAssertEqual(item(board, before[0].id).position, before[0].position, "what is above stays put")
        XCTAssertEqual(item(board, before[1].id).position, before[1].position, "the photo stays put")

        XCTAssertEqual(receipt(mira), MiraReceipt(
            changed: "Added a few words.", kept: "Moved things below down to make room."
        ))
        XCTAssertTrue(mira.receiptCanRevert)
        mira.revert(editor: board)
        XCTAssertEqual(board.items, before, "Revert takes the words away and the slide back")
        XCTAssertFalse(board.canUndo, "one turn, one undo step")
    }

    func testANarrowElementGivesTheWordsTheTextToolsWidth() async throws {
        let words = "Saturday morning"
        serve(#"{"name":"add_text","args":{"text":"\#(words)","role":"caption","below":"t2"}}"#)
        let board = page()
        let before = board.items
        let mira = coordinator()
        mira.ask("put a short poem here", editor: board)
        await settle(mira)

        let new = try XCTUnwrap(added(board, since: before).first)
        XCTAssertEqual(new.size.width, 230, accuracy: 0.5, "max(element width, 230)")
        XCTAssertEqual(top(new), 405 + 12, accuracy: 0.5)
        // Centred on the note (x 120) it would sit 5 from the edge: kept
        // inside the page's 24 margins, as its width cap is.
        XCTAssertEqual(new.position.x - new.size.width / 2, 24, accuracy: 0.5)
        XCTAssertEqual(receipt(mira)?.kept, "Everything else stayed put.")
    }

    // MARK: A title

    func testATitleLandsOnTopAt30PointAndThePageSlidesDown() async throws {
        let title = "Morning on the lake"
        serve(#"{"name":"add_text","args":{"text":"\#(title)","role":"title"}}"#)
        let board = page()
        let before = board.items
        let mira = coordinator()
        // gei zhe-ye jia ge biaoti: give this page a title.
        mira.ask("\u{7ED9}\u{8FD9}\u{9875}\u{52A0}\u{4E2A}\u{6807}\u{9898}", editor: board)
        await settle(mira)

        let new = try XCTUnwrap(added(board, since: before).first)
        XCTAssertEqual(block(new)?.text, title)
        XCTAssertEqual(block(new)?.pointSize, 30)
        // landTitle's geometry: 270 wide at x 150, 14 above the old top,
        // and the page slid down so the title's top is 36.
        let boxHeight = max(60, Memory.estimatedTextHeight(title, pointSize: 30, width: 270))
        XCTAssertEqual(new.size, CGSize(width: 270, height: boxHeight))
        XCTAssertEqual(new.position.x, 150, accuracy: 0.5)
        XCTAssertEqual(top(new), 36, accuracy: 0.5)
        let slide = top(item(board, before[0].id)) - top(before[0])
        XCTAssertEqual(top(item(board, before[0].id)), bottom(new) + 14, accuracy: 0.5)
        for old in before {
            XCTAssertEqual(item(board, old.id).position.y - old.position.y, slide, accuracy: 0.5,
                           "the page slides as one")
        }
        XCTAssertEqual(receipt(mira), MiraReceipt(
            changed: "Added a title.", kept: "Moved things below down to make room."
        ))
        mira.revert(editor: board)
        XCTAssertEqual(board.items, before)
        XCTAssertFalse(board.canUndo)
    }

    // MARK: Anything else: where the Text tool puts a new block

    func testWordsWithNoPlaceLandWhereTheTextToolPutsANewBlock() async throws {
        let words = "The morning was so calm the lake held its breath."
        serve(#"{"name":"add_text","args":{"text":"\#(words)"}}"#)
        let board = page()
        let before = board.items
        let mira = coordinator()
        mira.ask("add a sentence about how calm the morning was", editor: board)
        await settle(mira)

        let new = try XCTUnwrap(added(board, since: before).first)
        // The Text tool's new block: Josefin 21, ink #293322, 230 wide.
        XCTAssertEqual(block(new)?.pointSize, 21)
        XCTAssertEqual(block(new)?.fontName, "Josefin Sans")
        XCTAssertEqual(block(new)?.colorName, "#293322")
        XCTAssertEqual(new.size.width, 230, accuracy: 0.5)
        XCTAssertEqual(new.size.height, height(words, 21, 230), accuracy: 0.5)
        // The new block's top (an empty block's spot under t2, bottom 405),
        // grown down to fit the words, as typing grows a block.
        let empty = height("", 21, 230)
        let spot = ElementSpot.text(size: CGSize(width: 230, height: empty), below: 405)
        XCTAssertEqual(new.position.x, spot.x, accuracy: 0.5)
        XCTAssertEqual(top(new), spot.y - empty / 2, accuracy: 0.5)
        XCTAssertGreaterThan(top(new), 405, "never over what is there")
        for old in before { XCTAssertEqual(item(board, old.id), old, "nothing else moved") }
        XCTAssertEqual(receipt(mira), MiraReceipt(changed: "Added a few words.", kept: "Everything else stayed put."))
        mira.revert(editor: board)
        XCTAssertEqual(board.items, before)
    }

    func testAHandleThePageNeverHadFallsBackToTheTextToolsSpot() async throws {
        serve(#"{"name":"add_text","args":{"text":"A quiet line.","role":"text","below":"p9"}}"#)
        let board = page()
        let before = board.items
        let mira = coordinator()
        mira.ask("put a short poem here", editor: board)
        await settle(mira)

        let new = try XCTUnwrap(added(board, since: before).first)
        let empty = height("", 21, 230)
        XCTAssertEqual(top(new), ElementSpot.text(size: CGSize(width: 230, height: empty), below: 405).y - empty / 2,
                       accuracy: 0.5)
        for old in before { XCTAssertEqual(item(board, old.id), old) }
    }

    func testAPhotoDeletedBeforeTheReplyLandsFallsBackToTheTextToolsSpot() async throws {
        serve(#"{"name":"add_text","args":{"text":"A quiet line.","role":"caption","below":"p1"}}"#, delay: 0.4)
        let board = page()
        let photo = board.items[1].id
        let mira = coordinator()
        mira.ask("put a short poem here", editor: board)
        try await Task.sleep(for: .milliseconds(150))
        board.delete(itemID: photo)
        let before = board.items
        await settle(mira)

        let new = try XCTUnwrap(added(board, since: before).first, "the words still land")
        let empty = height("", 15, 230)
        XCTAssertEqual(new.size.width, 230, accuracy: 0.5)
        XCTAssertEqual(top(new), ElementSpot.text(size: CGSize(width: 230, height: empty), below: 405).y - empty / 2,
                       accuracy: 0.5)
        mira.revert(editor: board)
        XCTAssertEqual(board.items, before, "Revert takes back the words, not the delete")
    }

    // MARK: Several in one turn

    func testSeveralAdditionsUnderOneElementStackInOrder() async throws {
        serve("""
        {"name":"add_text","args":{"text":"First line.","role":"caption","below":"p1"}},
        {"name":"add_text","args":{"text":"Second, a little longer line of words.","role":"text","below":"p1"}},
        {"name":"add_text","args":{"text":"Last of all."}}
        """)
        let board = page()
        let before = board.items
        let mira = coordinator()
        mira.ask("put a short poem here", editor: board)
        await settle(mira)

        let new = added(board, since: before)
        XCTAssertEqual(new.compactMap { block($0)?.text }, ["First line.", "Second, a little longer line of words.",
                                                           "Last of all."])
        guard new.count == 3 else { return }
        XCTAssertEqual(top(new[0]), 372, accuracy: 0.5, "the first under the photo")
        XCTAssertEqual(top(new[1]), bottom(new[0]) + 12, accuracy: 0.5, "the second under the first")
        XCTAssertEqual(new[1].size.width, 300, accuracy: 0.5)
        let note = item(board, before[2].id)
        XCTAssertEqual(top(note), bottom(new[1]) + 12, accuracy: 0.5, "the note clears both")
        XCTAssertGreaterThan(top(new[2]), bottom(note), "the third below everything")
        XCTAssertGreaterThan(new[2].zIndex, new[1].zIndex)
        XCTAssertGreaterThan(new[1].zIndex, new[0].zIndex)
        XCTAssertEqual(receipt(mira)?.changed, "Added a few words.")

        mira.revert(editor: board)
        XCTAssertEqual(board.items, before, "all three and the slide go in one Revert")
        XCTAssertFalse(board.canUndo)
    }

    // MARK: With an edit in the same turn

    func testWordsAndAnEditInOneTurnLandAsOneStep() async throws {
        serve("""
        {"name":"add_text","args":{"text":"Mist over the water.","role":"caption","below":"p1"}},
        {"name":"edit_page","args":{"changes":[{"id":"t1","y":20}]}}
        """)
        let board = page()
        let before = board.items
        let mira = coordinator()
        mira.ask("put a short poem here", editor: board)
        await settle(mira)

        XCTAssertEqual(added(board, since: before).count, 1, "the words landed")
        XCTAssertEqual(top(item(board, before[0].id)), 20, accuracy: 0.5, "and the edit too")
        let new = try XCTUnwrap(added(board, since: before).first)
        XCTAssertEqual(top(new), 372, accuracy: 0.5, "under the photo as it stands after the edit")
        XCTAssertEqual(receipt(mira), MiraReceipt(
            changed: "Added a few words. Moved the text.", kept: "Moved things below down to make room."
        ))
        mira.revert(editor: board)
        XCTAssertEqual(board.items, before, "one Revert takes back both")
        XCTAssertFalse(board.canUndo)
    }
}

// The page read back: what landed, and where.
private extension MiraAddTextLandingTests {
    func receipt(_ mira: MiraCanvasCoordinator) -> MiraReceipt? {
        if case .receipt(let receipt) = mira.phase { return receipt }
        return nil
    }

    func added(_ board: CanvasViewModel, since before: [CanvasItem]) -> [CanvasItem] {
        let old = Set(before.map(\.id))
        return board.items.filter { !old.contains($0.id) }
    }

    func item(_ board: CanvasViewModel, _ id: CanvasItem.ID) -> CanvasItem {
        board.items.first { $0.id == id }!
    }

    func top(_ item: CanvasItem) -> CGFloat { item.position.y - item.size.height / 2 }
    func bottom(_ item: CanvasItem) -> CGFloat { item.position.y + item.size.height / 2 }

    /// The Kit's own measure when the view has wired none (tests, the probe).
    func height(_ text: String, _ pointSize: CGFloat, _ width: CGFloat) -> CGFloat {
        max(36, Memory.estimatedTextHeight(text, pointSize: pointSize, width: width))
    }

    func block(_ item: CanvasItem) -> TextBlock? {
        if case .text(let block) = item.content { return block }
        return nil
    }
}
