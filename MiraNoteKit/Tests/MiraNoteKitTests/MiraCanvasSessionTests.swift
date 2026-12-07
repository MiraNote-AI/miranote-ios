import XCTest
@testable import MiraNoteKit

/// The canvas Mira chat after the server forgot its session (idle TTL or a
/// restart, #289): the turn goes out again once, in a new session.
@MainActor
final class MiraCanvasSessionTests: XCTestCase {
    private func editor() -> CanvasViewModel {
        let model = CanvasViewModel(memory: Memory(items: [CanvasItem(
            content: .text(TextBlock(text: "Noodle shop", pointSize: 30)),
            position: CGPoint(x: 180, y: 300),
            size: CGSize(width: 304, height: 44)
        )]))
        model.canvasWidth = 393
        return model
    }

    private func coordinator(_ chat: SessionScript) -> MiraCanvasCoordinator {
        MiraCanvasCoordinator(
            text: ScriptedText(), chat: chat,
            workingDelay: .milliseconds(1), timeout: .seconds(5)
        )
    }

    /// Asks, and waits for the turn to settle: `ask` resets the phase to
    /// idle, so a settled phase is this turn's.
    private func turn(_ words: String, _ mira: MiraCanvasCoordinator, on board: CanvasViewModel) async {
        mira.ask(words, editor: board)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            switch mira.phase {
            case .idle, .working: try? await Task.sleep(for: .milliseconds(10))
            default: return
            }
        }
    }

    func testAnUnknownSessionStartsANewOneAndTheTurnIsAnswered() async {
        let chat = SessionScript([.reply("s-1"), .unknownSession, .reply("s-2"), .reply("s-2")])
        let mira = coordinator(chat)
        let board = editor()
        await turn("hello mira", mira, on: board)
        await turn("still there?", mira, on: board)
        guard case .reply(let message, _) = mira.phase else {
            return XCTFail("expected the resend's reply, got \(mira.phase)")
        }
        XCTAssertEqual(message, "ok")
        await turn("and now", mira, on: board)
        let sessions = await chat.sessions
        XCTAssertEqual(sessions, [nil, "s-1", nil, "s-2"], "the resend starts a session; the next turn carries it")
        let sent = await chat.sent
        XCTAssertEqual(sent, ["hello mira", "still there?", "still there?", "and now"])
    }

    /// One new session per turn, no loop: a second unknown-session answer
    /// is a failure.
    func testAnUnknownSessionIsResentOnlyOnce() async {
        let chat = SessionScript([.reply("s-1"), .unknownSession, .unknownSession])
        let mira = coordinator(chat)
        let board = editor()
        await turn("hello mira", mira, on: board)
        await turn("still there?", mira, on: board)
        guard case .failure = mira.phase else { return XCTFail("expected a failure, got \(mira.phase)") }
        let sessions = await chat.sessions
        XCTAssertEqual(sessions, [nil, "s-1", nil], "the resend went out with no session")
    }

    /// The server's 404 drops the dead session even when the resend then
    /// fails (offline): the next turn starts fresh, as in the Home chat.
    func testASecondTryThatFailsDropsTheForgottenSession() async {
        let chat = SessionScript([.reply("s-1"), .unknownSession, .offline, .reply("s-2")])
        let mira = coordinator(chat)
        let board = editor()
        await turn("hello mira", mira, on: board)
        await turn("still there?", mira, on: board)
        guard case .failure = mira.phase else { return XCTFail("expected a failure, got \(mira.phase)") }
        await turn("and now", mira, on: board)
        let sessions = await chat.sessions
        XCTAssertEqual(sessions, [nil, "s-1", nil, nil], "the dead session is not sent again")
    }

    /// Any other 404 (a wrong route, the tunnel's page) is not resent.
    func testAnotherNotFoundIsNotResent() async {
        let chat = SessionScript([.reply("s-1"), .notFound])
        let mira = coordinator(chat)
        let board = editor()
        await turn("hello mira", mira, on: board)
        await turn("still there?", mira, on: board)
        guard case .failure = mira.phase else { return XCTFail("expected a failure, got \(mira.phase)") }
        let sent = await chat.sent
        XCTAssertEqual(sent, ["hello mira", "still there?"])
    }

    /// A resent turn that edited the page carries no session on: the next
    /// turn starts fresh rather than in the dead one.
    func testAnEditAfterTheResendLeavesTheDeadSessionBehind() async {
        let chat = SessionScript([.reply("s-1"), .unknownSession, .edit("s-2"), .reply("s-3")])
        let mira = coordinator(chat)
        let board = editor()
        await turn("hello mira", mira, on: board)
        await turn("move the title above the photo", mira, on: board)
        guard case .receipt = mira.phase else { return XCTFail("expected the edit's receipt, got \(mira.phase)") }
        await turn("and now", mira, on: board)
        let sessions = await chat.sessions
        XCTAssertEqual(sessions, [nil, "s-1", nil, nil])
    }
}

/// Answers each canvas turn as scripted, in order; then replies.
private actor SessionScript: ChatService {
    enum Turn {
        case reply(String)
        case edit(String)
        case unknownSession
        case notFound
        case offline
    }

    private var turns: [Turn]
    private(set) var sent: [String] = []
    private(set) var sessions: [String?] = []

    init(_ turns: [Turn]) {
        self.turns = turns
    }

    func reply(
        to message: String, sessionID: String?,
        notes: [ChatNote], page: PageContext?
    ) async throws -> ChatReply {
        sent.append(message)
        sessions.append(sessionID)
        switch turns.isEmpty ? .reply("s") : turns.removeFirst() {
        case .reply(let session):
            return ChatReply(text: "ok", sessionID: session)
        case .edit(let session):
            return ChatReply(text: "Moved it up.", sessionID: session,
                             pageEdits: [ElementChange(handle: "t1", x: 28, y: 24)])
        case .unknownSession:
            throw BackendError.server(status: 404, detail: #"{"detail":"unknown session_id"}"#)
        case .notFound:
            throw BackendError.server(status: 404, detail: #"{"detail":"Not Found"}"#)
        case .offline:
            throw URLError(.notConnectedToInternet)
        }
    }
}
