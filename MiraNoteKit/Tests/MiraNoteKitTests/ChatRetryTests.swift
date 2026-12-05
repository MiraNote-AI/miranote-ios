import XCTest
@testable import MiraNoteKit

/// Try again under a failed Home chat reply (#267, QA 10) beyond the one
/// retry `ChatSendGuardTests` covers: a retry that fails again, a new
/// message in between, a second tap while the first retry is out, and
/// photos whose files iOS has purged from tmp.
@MainActor
final class ChatRetryTests: XCTestCase {
    private var imageDirectory: URL!

    override func setUp() {
        super.setUp()
        imageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChatRetryTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: imageDirectory)
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private func makeViewModel(_ chat: ChatService) -> ChatViewModel {
        ChatViewModel(
            service: chat, studio: MockImageStudioService(), transcription: MockVoiceTranscriptionService(),
            makeRecorder: { MockAudioRecorder() }, imageStore: ImageFileStore(directory: imageDirectory),
            describeTimeout: .milliseconds(300)
        )
    }

    private var offline: String { BackendError.offline.errorDescription ?? "" }

    func testARetryThatFailsAgainLeavesOneTurnWithTryAgain() async {
        let chat = TurnScript([.offline, .offline])
        let viewModel = makeViewModel(chat)
        await viewModel.send("noodle shop")
        await viewModel.retry()
        let sent = await chat.sent
        XCTAssertEqual(sent, ["noodle shop", "noodle shop"])
        XCTAssertEqual(viewModel.messages.map(\.text), ["noodle shop", offline])
        XCTAssertEqual(viewModel.failedTurn?.reply, viewModel.messages.last?.id, "Try again under the new failure")
    }

    /// The server forgot the session (TTL or restart, #281): the message
    /// goes out again once, in a new session, and gets its reply.
    func testAnUnknownSessionStartsANewOneAndTheMessageIsAnswered() async {
        let chat = TurnScript([.answer, .unknownSession, .answer, .answer])
        let viewModel = makeViewModel(chat)
        await viewModel.send("hello")
        await viewModel.send("still there?")
        await viewModel.send("and now")
        let sent = await chat.sent
        XCTAssertEqual(sent, ["hello", "still there?", "still there?", "and now"])
        let sessions = await chat.sessions
        XCTAssertEqual(sessions, [nil, "s", nil, "s"], "the resend starts a session; the next turn carries it")
        XCTAssertEqual(viewModel.messages.map(\.text), ["hello", "ok", "still there?", "ok", "and now", "ok"])
        XCTAssertNil(viewModel.failedTurn)
    }

    /// One new session per message, no loop: a second unknown-session
    /// answer is a failed turn with Try again.
    func testAnUnknownSessionIsResentOnlyOnce() async {
        let chat = TurnScript([.answer, .unknownSession, .unknownSession])
        let viewModel = makeViewModel(chat)
        await viewModel.send("hello")
        await viewModel.send("still there?")
        let sent = await chat.sent
        XCTAssertEqual(sent, ["hello", "still there?", "still there?"])
        let sessions = await chat.sessions
        XCTAssertEqual(sessions, [nil, "s", nil], "the resend went out with no session")
        XCTAssertEqual(viewModel.failedTurn?.reply, viewModel.messages.last?.id)
    }

    /// Any other 404 (a wrong route, the tunnel's page) is not a lost
    /// session: no resend.
    func testAnotherNotFoundIsNotResent() async {
        let chat = TurnScript([.answer, .notFound])
        let viewModel = makeViewModel(chat)
        await viewModel.send("hello")
        await viewModel.send("still there?")
        let sent = await chat.sent
        XCTAssertEqual(sent, ["hello", "still there?"])
        XCTAssertNotNil(viewModel.failedTurn)
    }

    /// The resend failed too (here offline): Try again does not send the
    /// forgotten session again, and the session it starts carries on.
    func testTryAgainAfterAFailedResendStartsANewSession() async {
        let chat = TurnScript([.answer, .unknownSession, .offline, .answer, .answer])
        let viewModel = makeViewModel(chat)
        await viewModel.send("hello")
        await viewModel.send("still there?")
        XCTAssertEqual(viewModel.failedTurn?.reply, viewModel.messages.last?.id, "Try again under the failure")
        await viewModel.retry()
        await viewModel.send("and now")
        let sent = await chat.sent
        XCTAssertEqual(sent, ["hello", "still there?", "still there?", "still there?", "and now"])
        let sessions = await chat.sessions
        XCTAssertEqual(sessions, [nil, "s", nil, nil, "s"], "Try again starts a session; the next turn carries it")
        XCTAssertEqual(viewModel.messages.map(\.text), ["hello", "ok", "still there?", "ok", "and now", "ok"])
        XCTAssertNil(viewModel.failedTurn)
    }

    /// Through the HTTP client: the chat server's 404 as FastAPI writes it
    /// is the one the app starts a new session on.
    func testTheServersOwn404OverHTTPStartsANewSession() async {
        let wire = WireSessions()
        StubURLProtocol.handler = { request in
            let body = (try? JSONSerialization.jsonObject(with: request.capturedBody ?? Data())) as? [String: Any]
            let session = body?["session_id"] as? String
            let count = wire.record(session)
            let answer = session == "s1"
                ? (404, #"{"detail":"unknown session_id"}"#)
                : (200, #"{"session_id":"s\#(count)","reply":"Reply \#(count).","tool_trace":[]}"#)
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            return (response, Data(answer.1.utf8))
        }
        let viewModel = makeViewModel(LiveChatService(
            baseURL: URL(string: "http://localhost:8003")!,
            client: HTTPClient(session: StubURLProtocol.makeSession(), betaToken: nil, userTokens: nil)
        ))
        await viewModel.send("hello")
        await viewModel.send("still there?")
        await viewModel.send("and now")
        XCTAssertEqual(wire.sessions, [nil, "s1", nil, "s3"], "the resend starts s3; the next turn carries it")
        XCTAssertEqual(viewModel.messages.map(\.text),
                       ["hello", "Reply 1.", "still there?", "Reply 3.", "and now", "Reply 4."])
        XCTAssertNil(viewModel.failedTurn)
    }

    /// A message sent after the failure takes Try again away; a later
    /// failure offers it for that message only, in its own place.
    func testOnlyTheLatestFailureIsRetriedInItsPlace() async {
        let chat = TurnScript([.answer, .offline, .offline, .answer])
        let viewModel = makeViewModel(chat)
        await viewModel.send("hello")
        await viewModel.send("first")
        await viewModel.send("second")
        await viewModel.retry()
        let sent = await chat.sent
        XCTAssertEqual(sent, ["hello", "first", "second", "second"])
        XCTAssertEqual(viewModel.messages.map(\.text), ["hello", "ok", "first", offline, "second", "ok"])
        let sessions = await chat.sessions
        XCTAssertEqual(sessions.last, "s", "the retry goes out in the conversation's session")
        XCTAssertNil(viewModel.failedTurn)
    }

    /// Try again is gone as soon as a new message goes out: a tap that
    /// lands while that message is answered sends nothing.
    func testANewMessageOnItsWayTakesTryAgainAway() async {
        let chat = TurnScript([.offline, .slowAnswer])
        let viewModel = makeViewModel(chat)
        await viewModel.send("first")
        let next = Task { await viewModel.send("second") }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(viewModel.isResponding)
        XCTAssertNil(viewModel.failedTurn)
        await viewModel.retry()
        await next.value
        let sent = await chat.sent
        XCTAssertEqual(sent, ["first", "second"])
        XCTAssertEqual(viewModel.messages.map(\.text), ["first", offline, "second", "ok"])
    }

    /// A second tap while the retry is out sends nothing more.
    func testASecondTapWhileTheRetryIsOutIsHeld() async {
        let chat = TurnScript([.offline, .slowAnswer])
        let viewModel = makeViewModel(chat)
        await viewModel.send("first")
        let retry = Task { await viewModel.retry() }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(viewModel.isResponding)
        await viewModel.retry()
        await retry.value
        let sent = await chat.sent
        XCTAssertEqual(sent, ["first", "first"])
        XCTAssertEqual(viewModel.messages.map(\.text), ["first", "ok"])
    }

    /// The photos go out again from memory: iOS may have purged the failed
    /// message's copy from tmp in the meantime.
    func testARetrySendsThePhotosAfterTheirFilesWerePurged() async throws {
        let chat = TurnScript([.offline, .answer])
        let viewModel = makeViewModel(chat)
        await viewModel.send("look", images: [MockImageStudioService.tinyPNG])
        let store = ImageFileStore(directory: imageDirectory)
        store.delete(fileName: try XCTUnwrap(viewModel.messages.first?.imageFileNames.first))
        await viewModel.retry()
        let resent = try XCTUnwrap(viewModel.messages.first?.imageFileNames.first)
        XCTAssertTrue(store.exists(fileName: resent), "the photo is saved again with the resent message")
        let sent = await chat.sent
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent.last?.hasPrefix("(photo) ") == true, "the photo went out again: \(sent)")
        XCTAssertEqual(viewModel.messages.map(\.text), ["look", "ok"])
    }

    /// Offline, the photo could not be looked at either, so the composer
    /// says Mira answered from the words alone. A retry that gets the
    /// photo seen must not leave that line up; typing would have cleared it.
    func testARetryClearsTheFailedTurnsPhotoHint() async {
        let viewModel = ChatViewModel(
            service: TurnScript([.offline, .answer]), studio: BlindOnceStudio(),
            transcription: MockVoiceTranscriptionService(), makeRecorder: { MockAudioRecorder() },
            imageStore: ImageFileStore(directory: imageDirectory), describeTimeout: .milliseconds(300)
        )
        await viewModel.send("look", images: [MockImageStudioService.tinyPNG])
        XCTAssertEqual(viewModel.hint, .photoUnseen)
        await viewModel.retry()
        XCTAssertNil(viewModel.hint, "the photo was seen this time: \(String(describing: viewModel.hint?.text))")
    }
}

/// Cannot look at the first photo (as when offline), then sees.
private final class BlindOnceStudio: ImageStudioService, @unchecked Sendable {
    private let lock = NSLock()
    private var looked = 0
    private let mock = MockImageStudioService()

    func describe(image: Data) async throws -> String {
        let first = lock.withLock { looked += 1; return looked == 1 }
        if first { throw BackendError.offline }
        return try await mock.describe(image: image)
    }

    func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data] { [] }
    func cutout(image: Data, target: String?) async throws -> Data { image }
    func stylize(image: Data, instruction: String) async throws -> Data { image }
    func outline(image: Data) async throws -> Data { image }
}

/// Answers each reply as scripted, in order; then answers.
private actor TurnScript: ChatService {
    enum Turn { case offline, answer, slowAnswer, unknownSession, notFound }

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
        let turn = turns.isEmpty ? .answer : turns.removeFirst()
        switch turn {
        case .offline:
            throw BackendError.offline
        case .unknownSession:
            throw BackendError.server(status: 404, detail: #"{"detail":"unknown session_id"}"#)
        case .notFound:
            throw BackendError.server(status: 404, detail: #"{"detail":"Not Found"}"#)
        case .slowAnswer:
            try? await Task.sleep(for: .milliseconds(300))
            return ChatReply(text: "ok", sessionID: "s")
        case .answer:
            return ChatReply(text: "ok", sessionID: "s")
        }
    }
}

/// The session ids the stubbed chat server saw, in order.
private final class WireSessions: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String?] = []

    var sessions: [String?] { lock.withLock { seen } }

    /// Records one request; returns how many there have been.
    func record(_ session: String?) -> Int {
        lock.withLock {
            seen.append(session)
            return seen.count
        }
    }
}
