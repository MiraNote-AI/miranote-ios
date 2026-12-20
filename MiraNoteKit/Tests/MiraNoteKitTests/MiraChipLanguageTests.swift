import XCTest
@testable import MiraNoteKit

/// ios #166 (phase 1, 4c): the chips' fast path sends the app's own
/// instruction, not the user's words. The server's language guard checks
/// the reply against that message, so an English instruction on a Chinese
/// page had the words rewritten into English. The instruction is written
/// in the page's language instead.
@MainActor
final class MiraChipLanguageTests: XCTestCase {
    private actor Messages {
        private(set) var all: [String] = []
        func add(_ message: String) { all.append(message) }
    }

    private struct RecordingChat: ChatService {
        let messages = Messages()
        var reply = "Lake mornings"

        func reply(
            to message: String, sessionID: String?, notes: [ChatNote], page: PageContext?
        ) async throws -> ChatReply {
            await messages.add(message)
            return ChatReply(text: reply, sessionID: "s")
        }
    }

    /// U+4E00..U+9FFF, the range the server's guard reads.
    private func hasHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private func board(
        _ words: String, photoSummary: String = "A wooden pier on a calm lake at sunrise."
    ) -> CanvasViewModel {
        CanvasViewModel(memory: Memory(items: [
            CanvasItem(content: .text(TextBlock(text: words, pointSize: 17)),
                       position: CGPoint(x: 180, y: 90), size: CGSize(width: 320, height: 84)),
            // Vision describes photos in English on every page.
            CanvasItem(content: .image(ImageRef(displayName: "pier", summary: photoSummary)),
                       position: CGPoint(x: 180, y: 260), size: CGSize(width: 300, height: 200))
        ]))
    }

    /// wo-men zu le yi jian xiao mu-wu, mei tian zao-fan qian dou qu hu shang hua chuan.
    private let chinese = "\u{6211}\u{4EEC}\u{79DF}\u{4E86}\u{4E00}\u{95F4}\u{5C0F}\u{6728}\u{5C4B}\u{FF0C}"
        + "\u{6BCF}\u{5929}\u{65E9}\u{996D}\u{524D}\u{90FD}\u{53BB}\u{6E56}\u{4E0A}\u{5212}\u{8239}\u{3002}"

    private func titleChipMessage(on editor: CanvasViewModel) async -> String? {
        let chat = RecordingChat()
        let mira = MiraCanvasCoordinator(text: ScriptedText(), chat: chat, workingDelay: .milliseconds(1),
                                         timeout: .seconds(5))
        mira.askQuickAction("Add soft title", editor: editor)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            if case .receipt = mira.phase { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await chat.messages.all.first
    }

    func testTheTitleChipAsksInChineseOnAChinesePage() async throws {
        let sent = await titleChipMessage(on: board(chinese))
        let message = try XCTUnwrap(sent)
        XCTAssertTrue(hasHan(message), "the guard must read a Chinese ask: \(message)")
    }

    func testTheTitleChipStillAsksInEnglishOnAnEnglishPage() async throws {
        let sent = await titleChipMessage(on: board("We rowed out every morning."))
        let message = try XCTUnwrap(sent)
        XCTAssertFalse(hasHan(message))
        XCTAssertTrue(message.hasPrefix("Give this page a short, soft title"), "the English ask is unchanged")
    }

    func testTheCaptionPathAsksInChineseOnAChinesePage() async throws {
        let chat = RecordingChat(reply: "\u{6E56}\u{9762}\u{5F88}\u{9759}\u{3002}")
        let notes = [ChatNote(page: board(chinese).composedMemory())]
        _ = try await MiraIntent.addCaption(pageNotes: notes).perform(
            text: ScriptedText(), chat: chat, sessionID: nil, imageStudio: MockImageStudioService()
        )
        let sent = await chat.messages.all.first
        let message = try XCTUnwrap(sent)
        XCTAssertTrue(hasHan(message), message)
    }

    func testAnEnglishPhotoSentenceDoesNotMakeAChinesePageEnglish() async throws {
        // A short Chinese page under a long English photo sentence is still
        // a Chinese page: the photo's words are vision's, not the writer's.
        let long = "A wooden pier stretching into a calm lake at sunrise, with mist over the water and hills behind."
        let sent = await titleChipMessage(on: board("\u{6E56}\u{8FB9}", photoSummary: long))
        let message = try XCTUnwrap(sent)
        XCTAssertTrue(hasHan(message), message)
    }
}
