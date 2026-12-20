import XCTest
@testable import MiraNoteKit

/// ios #166: how the coordinator treats a turn that carries `add_text`,
/// beyond the geometry (MiraAddTextLandingTests): the view's measure is
/// used, `add_text` wins over a `create_note` in the same turn, and the
/// chips' own title still lands as before.
@MainActor
final class MiraTextPlacedTests: XCTestCase {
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

    private func waitForReceipt(_ mira: MiraCanvasCoordinator) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            if case .receipt = mira.phase { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testTheViewsMeasureSizesTheWords() async throws {
        var chat = ScriptedChat()
        chat.textAdditions = [TextAddition(text: "Mist over the water.", role: .text, below: "p1")]
        let board = page()
        let mira = coordinator(chat)
        var asked: [String] = []
        mira.measureText = { text, pointSize, fontName, width in
            asked.append("\(text)|\(pointSize)|\(fontName)|\(width)")
            return 77
        }
        mira.ask("put a short poem here", editor: board)
        await waitForReceipt(mira)

        let new = try XCTUnwrap(board.items.last)
        XCTAssertEqual(new.size, CGSize(width: 300, height: 77))
        XCTAssertTrue(asked.contains("Mist over the water.|21.0|Josefin Sans|300.0"),
                      "measured in the Text tool's face at the landing width: \(asked)")
    }

    func testAddTextWinsOverACreateNoteInTheSameTurn() async {
        var chat = ScriptedChat()
        chat.textAdditions = [TextAddition(text: "Mist over the water.", role: .caption, below: "p1")]
        chat.pageDraft = ChatPageDraft(title: "Lake", body: "Mist over the water.")
        let board = page()
        let mira = coordinator(chat)
        mira.ask("put a short poem here", editor: board)
        await waitForReceipt(mira)
        XCTAssertEqual(board.items.count, 2, "the words land once, not twice")
    }

    func testACreateNoteAloneStillLandsThroughTheDraft() async {
        // An older server (no `can` support) answers with create_note.
        var chat = ScriptedChat()
        chat.pageDraft = ChatPageDraft(title: "Lake", body: "Mist over the water.")
        let board = page()
        let mira = coordinator(chat)
        mira.ask("put a short poem here", editor: board)
        await waitForReceipt(mira)
        XCTAssertEqual(board.items.count, 2)
        XCTAssertEqual(mira.phase, .receipt(MiraReceipt(
            changed: "Added a few words.", kept: "Everything else stayed put.")))
    }

    func testTheChipsTitleLandsAsItAlwaysDid() async throws {
        var chat = ScriptedChat()
        chat.reply = "Lake mornings"
        let board = page()
        let before = board.items
        let mira = coordinator(chat)
        mira.askQuickAction("Add soft title", editor: board)
        await waitForReceipt(mira)

        let title = try XCTUnwrap(board.items.last)
        let boxHeight = max(60, Memory.estimatedTextHeight("Lake mornings", pointSize: 30, width: 270))
        XCTAssertEqual(title.size, CGSize(width: 270, height: boxHeight))
        XCTAssertEqual(title.position.x, 150)
        // 14 above the photo's top (160), with room to spare: no slide.
        XCTAssertEqual(title.position.y + boxHeight / 2, 146, accuracy: 0.5)
        XCTAssertEqual(board.items.first?.position, before.first?.position)
        XCTAssertEqual(mira.phase, .receipt(MiraReceipt(
            changed: "Added a soft title.", kept: "Your words and photos are unchanged.")))
        mira.revert(editor: board)
        XCTAssertEqual(board.items, before)
        XCTAssertFalse(board.canUndo)
    }
}
