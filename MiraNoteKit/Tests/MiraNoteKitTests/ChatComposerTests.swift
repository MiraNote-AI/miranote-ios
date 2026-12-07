import XCTest
@testable import MiraNoteKit

/// The chat composer's voice and photo paths: dictation fills the draft (it
/// is never sent on release) and staged photos ride with the message as
/// their descriptions, since the chat backend is text-only.
@MainActor
final class ChatComposerTests: XCTestCase {
    private var imageDirectory: URL!

    override func setUp() {
        super.setUp()
        imageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChatComposerTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: imageDirectory)
        super.tearDown()
    }

    private func makeViewModel(
        chat: MessageCapturingChat = MessageCapturingChat(),
        studio: ImageStudioService = MockImageStudioService(),
        transcription: VoiceTranscriptionService = MockVoiceTranscriptionService(),
        recorder: @escaping @MainActor () -> AudioRecording = { MockAudioRecorder() }
    ) -> ChatViewModel {
        ChatViewModel(
            service: chat, studio: studio, transcription: transcription,
            makeRecorder: recorder, imageStore: ImageFileStore(directory: imageDirectory)
        )
    }

    // MARK: - Staging

    func testAStagedPhotoAloneCanBeSent() {
        let viewModel = makeViewModel()
        XCTAssertFalse(viewModel.canSend)
        viewModel.stageImage(MockImageStudioService.tinyPNG)
        XCTAssertTrue(viewModel.canSend, "a photo is a message even with no words")
    }

    func testStagingStopsAtFourAndRemovesByIndex() {
        let viewModel = makeViewModel()
        for byte in 0..<6 { viewModel.stageImage(Data([UInt8(byte)])) }
        XCTAssertEqual(viewModel.stagedImages.count, ChatViewModel.maxStagedImages)
        XCTAssertFalse(viewModel.canStageMoreImages)

        viewModel.removeStagedImage(at: 1)
        XCTAssertEqual(viewModel.stagedImages, [Data([0]), Data([2]), Data([3])])
        viewModel.removeStagedImage(at: 9)
        XCTAssertEqual(viewModel.stagedImages.count, 3, "an out-of-range remove is ignored")
    }

    // MARK: - Sending photos

    func testPhotoDescriptionPrefixesTheMessage() async {
        let chat = MessageCapturingChat()
        let viewModel = makeViewModel(chat: chat, studio: DescribingStudio(result: .success("a bowl of ramen")))
        viewModel.stageImage(MockImageStudioService.tinyPNG)
        viewModel.draft = "what should I write about this?"

        await viewModel.sendDraft()

        let sent = await chat.messages.all
        XCTAssertEqual(sent, ["(photo) a bowl of ramen\nwhat should I write about this?"])
        XCTAssertTrue(viewModel.stagedImages.isEmpty)
        XCTAssertEqual(viewModel.draft, "")
        XCTAssertNil(viewModel.hint)
    }

    func testTheBubbleKeepsTheUsersWordsAndThePhoto() async {
        let viewModel = makeViewModel(studio: DescribingStudio(result: .success("a bowl of ramen")))
        viewModel.stageImage(MockImageStudioService.tinyPNG)
        viewModel.draft = "look"

        await viewModel.sendDraft()

        let user = viewModel.messages.first { $0.role == .user }
        XCTAssertEqual(user?.text, "look", "the description is for Mira, not the bubble")
        XCTAssertEqual(user?.imageFileNames.count, 1)
        let stored = user?.imageFileNames.first.flatMap {
            ImageFileStore(directory: imageDirectory).data(forFileName: $0)
        }
        XCTAssertEqual(stored, MockImageStudioService.tinyPNG)
    }

    func testAPhotoWithNoWordsSendsItsDescription() async {
        let chat = MessageCapturingChat()
        let viewModel = makeViewModel(chat: chat, studio: DescribingStudio(result: .success("a sunset")))
        viewModel.stageImage(MockImageStudioService.tinyPNG)
        viewModel.stageImage(MockImageStudioService.tinyPNG)

        await viewModel.sendDraft()

        let sent = await chat.messages.all
        XCTAssertEqual(sent, ["(photo) a sunset\n(photo) a sunset"])
    }

    func testAFailedDescribeStillSendsTheWordsAndSaysSo() async {
        let chat = MessageCapturingChat()
        let viewModel = makeViewModel(chat: chat, studio: DescribingStudio(result: .failure(URLError(.timedOut))))
        viewModel.stageImage(MockImageStudioService.tinyPNG)
        viewModel.draft = "hello"

        await viewModel.sendDraft()

        let sent = await chat.messages.all
        XCTAssertEqual(sent, ["(photo) a photo Mira could not look at\nhello"])
        XCTAssertEqual(viewModel.hint, .photoUnseen)
        XCTAssertEqual(viewModel.messages.last?.role, .assistant, "Mira still answered")
    }

    // MARK: - Photos before AI consent (#151)

    /// The chat on the consent wrappers, the sheet answering `answer`.
    private func askingViewModel(answering answer: Bool, chat: MessageCapturingChat) -> (ChatViewModel, () -> Void) {
        let suite = "chat-consent-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let consent = AIConsent(defaults: defaults)
        consent.present = { [unowned consent] in Task { @MainActor in consent.answer(answer) } }
        let services = ServiceContainer(
            textTransform: MockTextTransformService(),
            voiceTranscription: MockVoiceTranscriptionService(),
            stickerGeneration: MockStickerGenerationService(),
            styleTransfer: MockStyleTransferService(),
            chat: chat,
            imageStudio: DescribingStudio(result: .success("a sunset"))
        ).asking(consent)
        let viewModel = ChatViewModel(
            service: services.chat, studio: services.imageStudio, transcription: services.voiceTranscription,
            makeRecorder: { MockAudioRecorder() }, imageStore: ImageFileStore(directory: imageDirectory)
        )
        return (viewModel, { defaults.removePersistentDomain(forName: suite) })
    }

    /// A photo in the first message, before consent: Continue comes before
    /// the photo is looked at, so Mira gets its description, not "a photo
    /// Mira could not look at".
    func testAFirstPhotoBeforeConsentIsDescribedAfterContinue() async {
        let chat = MessageCapturingChat()
        let (viewModel, cleanUp) = askingViewModel(answering: true, chat: chat)
        defer { cleanUp() }
        viewModel.stageImage(MockImageStudioService.tinyPNG)
        viewModel.draft = "look"

        await viewModel.sendDraft()

        let sent = await chat.messages.all
        XCTAssertEqual(sent, ["(photo) a sunset\nlook"])
        XCTAssertNil(viewModel.hint, "the photo was seen")
    }

    func testAFirstPhotoAndNotNowSendNothingAndSayWhy() async {
        let chat = MessageCapturingChat()
        let (viewModel, cleanUp) = askingViewModel(answering: false, chat: chat)
        defer { cleanUp() }
        viewModel.stageImage(MockImageStudioService.tinyPNG)
        viewModel.draft = "look"

        await viewModel.sendDraft()

        let sent = await chat.messages.all
        XCTAssertEqual(sent, [])
        XCTAssertNil(viewModel.hint, "not a photo Mira could not see: nothing was asked")
        XCTAssertEqual(viewModel.messages.last?.text, AIConsentError.notNow.errorDescription)
    }

    // MARK: - Voice

    func testTranscriptFillsAnEmptyDraft() {
        let viewModel = makeViewModel()
        XCTAssertNotNil(viewModel.insertTranscript("  a quiet morning  "))
        XCTAssertEqual(viewModel.draft, "a quiet morning")
    }

    func testTranscriptAppendsAfterTypedWords() {
        let viewModel = makeViewModel()
        viewModel.draft = "Today"
        viewModel.insertTranscript("was slow")
        XCTAssertEqual(viewModel.draft, "Today was slow")
    }

    func testAnEmptyTranscriptChangesNothing() {
        let viewModel = makeViewModel()
        viewModel.draft = "keep me"
        XCTAssertNil(viewModel.insertTranscript("   "))
        XCTAssertEqual(viewModel.draft, "keep me")
    }

    func testTranscriptLandsAtTheCaret() {
        let viewModel = makeViewModel()
        viewModel.draft = "Lunch by the lake"
        let caret = viewModel.insertTranscript("with Sam", at: 5)
        XCTAssertEqual(viewModel.draft, "Lunch with Sam by the lake")
        XCTAssertEqual(caret, 14, "the caret sits just after the spoken words")
    }

    func testSendWaitsForATakeBeingWrittenDown() async {
        let transcriber = GatedTranscription()
        let viewModel = makeViewModel(transcription: transcriber)
        viewModel.draft = "Typed first"
        viewModel.startVoice()
        let finishing = Task { await viewModel.finishVoice() }
        let writing = await eventually { viewModel.voice == .transcribing }
        XCTAssertTrue(writing)
        XCTAssertFalse(viewModel.canSend, "Send would go without the spoken words")
        await viewModel.sendDraft()
        XCTAssertTrue(viewModel.messages.isEmpty, "Return sent while the words were on their way")
        transcriber.calls.releaseNext(.success("and spoken after"))
        await finishing.value
        XCTAssertEqual(viewModel.draft, "Typed first and spoken after")
        XCTAssertTrue(viewModel.canSend)
    }

    func testTapThenFinishFillsTheFieldAndSendsNothing() async {
        let chat = MessageCapturingChat()
        let viewModel = makeViewModel(chat: chat, transcription: FixedTranscription(text: "noodles by the bridge"))

        viewModel.startVoice()
        guard case .recording = viewModel.voice else { return XCTFail("recording after press") }
        await viewModel.finishVoice()

        XCTAssertEqual(viewModel.draft, "noodles by the bridge")
        XCTAssertEqual(viewModel.voice, .idle)
        XCTAssertTrue(viewModel.messages.isEmpty, "voice-to-text, not auto-send")
        let sent = await chat.messages.all
        XCTAssertTrue(sent.isEmpty)
    }

    func testSilenceSaysNoWordsWereCaught() async {
        let viewModel = makeViewModel(transcription: FixedTranscription(text: " "))
        viewModel.startVoice()
        await viewModel.finishVoice()
        XCTAssertEqual(viewModel.hint, .noWords)
        XCTAssertEqual(viewModel.draft, "")
    }

    func testMicDeniedPointsAtSettings() async {
        let viewModel = makeViewModel(recorder: { DeniedRecorder() })
        viewModel.startVoice()
        await viewModel.finishVoice()
        XCTAssertEqual(viewModel.hint?.opensSettings, true)
        XCTAssertEqual(viewModel.hint?.text, RecordingError.microphonePermissionDenied.errorDescription)
        XCTAssertEqual(viewModel.voice, .idle)
    }

    /// #292: a take's hint is the mic's, for VoiceOver to hear on it; a
    /// photo's is not.
    func testATakesHintIsTheMicsAndAPhotosIsNot() async {
        let silent = makeViewModel(transcription: FixedTranscription(text: " "))
        silent.startVoice()
        await silent.finishVoice()
        XCTAssertEqual(silent.hint?.aboutATake, true, "no words caught")

        let denied = makeViewModel(recorder: { DeniedRecorder() })
        denied.startVoice()
        await denied.finishVoice()
        XCTAssertEqual(denied.hint?.aboutATake, true, "the mic could not start")

        XCTAssertTrue(ChatHint.transcriberUnreachable.aboutATake)
        XCTAssertFalse(ChatHint.photoUnseen.aboutATake)
        XCTAssertFalse(ChatHint.photoNotLoaded.aboutATake)
    }

    func testCancelKeepsNothing() async {
        let viewModel = makeViewModel(transcription: FixedTranscription(text: "should not land"))
        viewModel.startVoice()
        viewModel.cancelVoice()
        await viewModel.finishVoice()
        XCTAssertEqual(viewModel.voice, .idle)
        XCTAssertEqual(viewModel.draft, "")
        XCTAssertNil(viewModel.hint)
    }
}

/// Harness seed 104550386822017: hold, slide away, hold again; the first
/// take's mic then fails to come up (late), the second's comes up. The
/// failure is the first take's: the second records on, and its words land.
/// Before, the failure ended the second take and left its mic on unseen.
@MainActor
final class ChatVoiceOrderingTests: XCTestCase {
    func testALateStartFailureOfASlidAwayTakeLeavesTheNewTakeRecording() async {
        let mics = MicLedger()
        let transcriber = GatedTranscription()
        let viewModel = ChatViewModel(
            service: MessageCapturingChat(), studio: MockImageStudioService(), transcription: transcriber,
            makeRecorder: { mics.makeRecorder() },
            imageStore: ImageFileStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("ChatVoiceOrderingTests-\(UUID().uuidString)"))
        )
        viewModel.startVoice()
        viewModel.cancelVoice()
        viewModel.startVoice()
        mics.starts.release(0, .failure(GateError()))
        mics.starts.release(1, .success(()))
        let live = await eventually { mics.live == 1 }
        XCTAssertTrue(live, "the second take's mic came up")
        guard case .recording = viewModel.voice else { return XCTFail("the second take was ended by the first's failure") }

        let finishing = Task { await viewModel.finishVoice() }
        transcriber.calls.releaseNext(.success("lunch with Sam"))
        await finishing.value
        XCTAssertEqual(viewModel.draft, "lunch with Sam")
        XCTAssertEqual(mics.live, 0, "a microphone left on")
    }
}

struct MessageCapturingChat: ChatService {
    let messages = MessageLog()

    func reply(
        to message: String, sessionID: String?,
        notes: [ChatNote], page: PageContext?
    ) async throws -> ChatReply {
        await messages.record(message)
        return ChatReply(text: "ok", sessionID: "s")
    }
}

actor MessageLog {
    private(set) var all: [String] = []

    func record(_ message: String) {
        all.append(message)
    }
}

private struct DescribingStudio: ImageStudioService {
    let result: Result<String, Error>

    func describe(image: Data) async throws -> String { try result.get() }
    func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data] { [] }
    func cutout(image: Data, target: String?) async throws -> Data { image }
    func stylize(image: Data, instruction: String) async throws -> Data { image }
    func outline(image: Data) async throws -> Data { image }
}

private struct FixedTranscription: VoiceTranscriptionService {
    let text: String

    func transcribe(audio: Data, filename: String) async throws -> String { text }
}

@MainActor
private final class DeniedRecorder: AudioRecording {
    var isRecording: Bool { false }
    var level: Float { 0 }
    func start() async throws { throw RecordingError.microphonePermissionDenied }
    func stop() async throws -> Data { Data() }
}
