import XCTest
@testable import MiraNoteKit

/// A beta cap is shared by every tester: it never raises the Plus
/// paywall, and a dictation the transcriber turns away with a 429 or 503
/// keeps its take (#311).
@MainActor
final class BetaCapTests: XCTestCase {
    private final class Capped: TextTransformService, @unchecked Sendable {
        var tries = 0
        let limit: AILimit
        init(_ limit: AILimit) { self.limit = limit }
        func transform(_ text: String, mode: TextTransformMode, around: TextSurroundings?) async throws -> String {
            tries += 1
            throw BackendError.limitReached(limit)
        }
        func rewrite(_ text: String, instruction: String, around: TextSurroundings?) async throws -> String {
            try await transform(text, mode: .expand)
        }
        func expand(inserting insert: ExpandInsert) async throws -> String {
            try await transform(insert.text, mode: .expand)
        }
    }

    func testABetaCapNeverRaisesThePaywallOrSyncsPlus() async {
        let consent = AIConsent(defaults: UserDefaults(suiteName: "beta-\(UUID().uuidString)")!, grantedByDefault: true)
        var shown = 0
        var syncs = 0
        consent.limitReached = { _ in shown += 1 }
        consent.syncPlus = {
            syncs += 1
            return true
        }
        let beta = AILimit(feature: "expand", plan: "beta")
        let text = Capped(beta)
        let services = ServiceContainer(
            textTransform: text, voiceTranscription: MockVoiceTranscriptionService(),
            stickerGeneration: MockStickerGenerationService(), styleTransfer: MockStyleTransferService()
        ).asking(consent)
        do {
            _ = try await services.textTransform.transform("tea", mode: .expand)
            XCTFail("expected the cap")
        } catch {
            XCTAssertEqual(error as? BackendError, .limitReached(beta))
        }
        XCTAssertEqual(shown, 0)
        XCTAssertEqual(syncs, 0)
        XCTAssertEqual(text.tries, 1, "no second try: Plus cannot lift a shared cap")
    }

    func testABetaBodyKeepsItsPlanAndResetTime() throws {
        let body = #"{"reason": "quota", "feature": "chat", "plan": "beta", "limit": 50,"#
            + #" "resets_at": "2026-12-24T00:00:00+00:00"}"#
        let limit = try XCTUnwrap(AILimit(body: Data(body.utf8)))
        XCTAssertEqual(limit.plan, "beta")
        XCTAssertFalse(limit.isFree)
        XCTAssertEqual(limit.resetsAt, ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z"))
    }

    func testTheBetaCopySaysWhenTheCapResetsInThePhonesTime() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let resets = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z"))
        let time = resets.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                     locale: AppSettings.shared.language.locale, timeZone: zone))
        let message = BackendError.betaCapMessage(AILimit(feature: "chat", plan: "beta", resetsAt: resets),
                                                  timeZone: zone)
        XCTAssertEqual(message, "The beta's shared allowance for this is used up today. It resets at \(time).")
        XCTAssertFalse(message.contains("Plus"))
        XCTAssertEqual(BackendError.limitReached(AILimit(feature: "chat", plan: "beta", resetsAt: resets))
            .errorDescription?.hasPrefix("The beta's shared allowance"), true)
    }

    func testABetaCapWithoutATimeResetsAtTheNextUTCMidnight() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-23T15:30:00Z"))
        let next = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z"))
        XCTAssertEqual(AILimit(feature: "chat", plan: "beta").resetTime(after: now), next)
    }

    // MARK: Dictation takes kept on a 429 or 503

    /// Turns the first calls away with `failures`, then transcribes; keeps
    /// what it was sent.
    private final class TurnsAway: VoiceTranscriptionService, @unchecked Sendable {
        var failures: [Error]
        private(set) var sent: [Data] = []
        init(_ failures: [Error]) { self.failures = failures }
        func transcribe(audio: Data, filename: String) async throws -> String {
            sent.append(audio)
            if !failures.isEmpty { throw failures.removeFirst() }
            return "tea with Sam"
        }
    }

    private static let turnedAway: [(String, Error)] = [
        ("429 beta", BackendError.limitReached(AILimit(feature: "chat", plan: "beta"))),
        ("429 rate limit", BackendError.server(status: 429, detail: nil)),
        ("503 accounts", BackendError.server(status: 503, detail: #"{"reason": "accounts_unavailable"}"#))
    ]

    func testAChatTakeTurnedAwayIsSentAgainWithoutRecordingAnew() async {
        for (name, error) in Self.turnedAway {
            let take = Data("the take".utf8)
            let transcriber = TurnsAway([error])
            var recorders = 0
            let viewModel = ChatViewModel(
                service: MessageCapturingChat(), studio: MockImageStudioService(), transcription: transcriber,
                makeRecorder: {
                    recorders += 1
                    return MockAudioRecorder(cannedAudio: take)
                },
                imageStore: ImageFileStore(directory: FileManager.default.temporaryDirectory
                    .appendingPathComponent("beta-cap-\(UUID().uuidString)", isDirectory: true))
            )
            viewModel.startVoice()
            let landed = await viewModel.finishVoice()
            XCTAssertNil(landed, name)
            XCTAssertTrue(viewModel.holdsTake, name)
            XCTAssertEqual(viewModel.hint?.text.hasSuffix("Tap the mic to send your take again."), true, name)
            XCTAssertEqual(viewModel.draft, "", name)

            await viewModel.finishVoice()
            XCTAssertEqual(transcriber.sent, [take, take], "\(name): the same recording, sent again")
            XCTAssertEqual(recorders, 1, "\(name): nothing was recorded anew")
            XCTAssertEqual(viewModel.draft, "tea with Sam", name)
            XCTAssertFalse(viewModel.holdsTake, name)
        }
    }

    func testAChatTakeTurnedAwayForAnotherReasonIsNotKept() async {
        let viewModel = ChatViewModel(
            service: MessageCapturingChat(), studio: MockImageStudioService(),
            transcription: TurnsAway([BackendError.server(status: 500, detail: nil)]),
            makeRecorder: { MockAudioRecorder() },
            imageStore: ImageFileStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("beta-cap-\(UUID().uuidString)", isDirectory: true))
        )
        viewModel.startVoice()
        await viewModel.finishVoice()
        XCTAssertFalse(viewModel.holdsTake)
        XCTAssertEqual(viewModel.hint, .transcriberUnreachable)
    }

    func testATextScreenTakeTurnedAwayIsSentAgain() async {
        for (name, error) in Self.turnedAway {
            let take = Data("the take".utf8)
            let transcriber = TurnsAway([error])
            let viewModel = TextInputViewModel(
                voiceService: transcriber, recorder: MockAudioRecorder(cannedAudio: take))
            await viewModel.toggleDictation()
            await viewModel.toggleDictation()
            XCTAssertEqual(viewModel.text, "", name)
            XCTAssertEqual(viewModel.lastError?.hasSuffix("Tap the mic to send your take again."), true, name)

            await viewModel.toggleDictation()
            XCTAssertEqual(transcriber.sent, [take, take], name)
            XCTAssertEqual(viewModel.text, "tea with Sam", name)
            XCTAssertNil(viewModel.lastError, name)
        }
    }

    func testAStickerScreenTakeTurnedAwayIsSentAgain() async {
        for (name, error) in Self.turnedAway {
            let take = Data("the take".utf8)
            let transcriber = TurnsAway([error])
            let viewModel = AIStickerViewModel(
                voiceService: transcriber, recorder: MockAudioRecorder(cannedAudio: take))
            await viewModel.toggleDictation()
            await viewModel.toggleDictation()
            XCTAssertEqual(viewModel.prompt, "", name)
            XCTAssertEqual(viewModel.lastError?.hasSuffix("Tap the mic to send your take again."), true, name)

            await viewModel.toggleDictation()
            XCTAssertEqual(transcriber.sent, [take, take], name)
            XCTAssertEqual(viewModel.prompt, "tea with Sam", name)
        }
    }

    func testTheAccountsServiceDownOnADictationSaysSo() async {
        let viewModel = TextInputViewModel(
            voiceService: TurnsAway([Self.turnedAway[2].1]), recorder: MockAudioRecorder())
        await viewModel.toggleDictation()
        await viewModel.toggleDictation()
        XCTAssertTrue(viewModel.lastError?.hasPrefix(
            "MiraNote's sign-in service isn't answering right now. Try again shortly.") == true)
    }
}
