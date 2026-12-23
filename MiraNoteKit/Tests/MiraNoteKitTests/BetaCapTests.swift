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
        // 7:00 AM in Shanghai: the reset, 8:00 AM, is the same day (a fixed
        // "now", so the reset's day does not follow the clock).
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-23T23:00:00Z"))
        let time = resets.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                     locale: AppSettings.shared.language.locale, timeZone: zone))
        let message = BackendError.betaCapMessage(AILimit(feature: "chat", plan: "beta", resetsAt: resets),
                                                  now: now, timeZone: zone)
        XCTAssertEqual(message, "The beta's shared allowance for this is used up today. It resets at \(time).")
        XCTAssertFalse(message.contains("Plus"))
        XCTAssertEqual(BackendError.limitReached(AILimit(feature: "chat", plan: "beta", resetsAt: resets))
            .errorDescription?.hasPrefix("The beta's shared allowance"), true)
    }

    /// A phone's time zone and clock, the api's `resets_at`, and what the
    /// copy should say: the reset's day, and its time in en and zh-Hans.
    private struct ResetCase {
        let zone: String
        let now: String
        let resets: String
        let tomorrow: Bool
        let en: String
        let zh: String
    }

    private static func date(_ text: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: text))
    }

    /// The copy names the day when the reset is the phone's next day: 00:00
    /// UTC is 4:00 PM in Los Angeles (UTC-8) and 8:00 AM in Beijing (UTC+8),
    /// so a cap hit there in the evening resets tomorrow; earlier in the day
    /// the time alone says it. In the time of either language; the Chinese
    /// sentence itself is the app catalog's (LocalizationCatalogTests).
    func testTheBetaCopySaysTomorrowWhenTheCapResetsOnThePhonesNextDay() throws {
        let cases = [
            // Los Angeles at 10:00 AM: 4:00 PM today. At 5:00 PM: 4:00 PM tomorrow.
            ResetCase(zone: "America/Los_Angeles", now: "2026-12-23T18:00:00Z", resets: "2026-12-24T00:00:00Z",
                      tomorrow: false, en: "4:00 PM", zh: "16:00"),
            ResetCase(zone: "America/Los_Angeles", now: "2026-12-24T01:00:00Z", resets: "2026-12-25T00:00:00Z",
                      tomorrow: true, en: "4:00 PM", zh: "16:00"),
            // Beijing at 7:00 AM: 8:00 AM today. At 6:00 PM: 8:00 AM tomorrow.
            ResetCase(zone: "Asia/Shanghai", now: "2026-12-23T23:00:00Z", resets: "2026-12-24T00:00:00Z",
                      tomorrow: false, en: "8:00 AM", zh: "8:00"),
            ResetCase(zone: "Asia/Shanghai", now: "2026-12-23T10:00:00Z", resets: "2026-12-24T00:00:00Z",
                      tomorrow: true, en: "8:00 AM", zh: "8:00")
        ]
        for item in cases {
            let zone = try XCTUnwrap(TimeZone(identifier: item.zone))
            let resets = try Self.date(item.resets)
            let limit = AILimit(feature: "voice", plan: "beta", resetsAt: resets)
            for language in LanguageChoice.allCases {
                let name = "\(item.zone) at \(item.now), \(language)"
                let time = resets.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                             locale: language.locale, timeZone: zone))
                XCTAssertEqual(time.replacingOccurrences(of: "\u{202F}", with: " "),
                               language == .english ? item.en : item.zh, name)
                let message = BackendError.betaCapMessage(limit, now: try Self.date(item.now), timeZone: zone,
                                                          locale: language.locale)
                let when = item.tomorrow ? "tomorrow at \(time)" : "at \(time)"
                XCTAssertEqual(message, "The beta's shared allowance for this is used up today. It resets \(when).",
                               name)
            }
        }
    }

    /// Should the reset ever be later than tomorrow (00:00 UTC never is),
    /// the copy gives its date with the time, never a bare time.
    func testABetaCapResettingLaterThanTomorrowGivesTheDate() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        // 10:00 AM, Dec 22 in Los Angeles; the reset is 4:00 PM, Dec 24.
        let now = try Self.date("2026-12-22T18:00:00Z")
        let resets = try Self.date("2026-12-25T00:00:00Z")
        for language in LanguageChoice.allCases {
            let when = resets.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                                         locale: language.locale, timeZone: zone))
            XCTAssertTrue(when.contains(language == .english ? "Dec 24" : "12\u{6708}24\u{65E5}"), when)
            let message = BackendError.betaCapMessage(AILimit(feature: "voice", plan: "beta", resetsAt: resets),
                                                      now: now, timeZone: zone, locale: language.locale)
            XCTAssertEqual(message, "The beta's shared allowance for this is used up today. It resets on \(when).")
        }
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
            XCTAssertEqual(viewModel.hint?.text.hasSuffix("Tap the mic to send this recording again."), true, name)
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

    private func chat(
        _ transcriber: VoiceTranscriptionService, takes: [Data] = [Data("the take".utf8)]
    ) -> ChatViewModel {
        var recorded = 0
        return ChatViewModel(
            service: MessageCapturingChat(), studio: MockImageStudioService(), transcription: transcriber,
            makeRecorder: {
                defer { recorded += 1 }
                return MockAudioRecorder(cannedAudio: takes[min(recorded, takes.count - 1)])
            },
            imageStore: ImageFileStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("beta-cap-\(UUID().uuidString)", isDirectory: true))
        )
    }

    /// A take is held only while its caption shows: whatever clears the
    /// hint (the composer clears it when the draft changes -- typing or
    /// sending), a new take or a retry ends it, and the mic records anew.
    func testAHeldChatTakeEndsWithItsCaption() async {
        let clears: [(String, (ChatViewModel) -> Void)] = [
            ("the draft changes", { $0.hint = nil }),
            ("a new take starts", { $0.startVoice() })
        ]
        for (name, clear) in clears {
            let transcriber = TurnsAway([Self.turnedAway[0].1])
            let viewModel = chat(transcriber, takes: [Data("old".utf8), Data("new".utf8)])
            viewModel.startVoice()
            await viewModel.finishVoice()
            XCTAssertTrue(viewModel.holdsTake, name)

            clear(viewModel)
            XCTAssertFalse(viewModel.holdsTake, name)
            if case .recording = viewModel.voice {} else { viewModel.startVoice() }
            await viewModel.finishVoice()
            XCTAssertEqual(transcriber.sent, [Data("old".utf8), Data("new".utf8)], "\(name): the new take was sent")
        }
    }

    /// A recording in progress is the one sent, never the held take --
    /// even with the held take's caption back on the screen.
    func testARecordingInProgressIsSentNotTheHeldTake() async {
        let transcriber = TurnsAway([Self.turnedAway[0].1])
        let viewModel = chat(transcriber, takes: [Data("old".utf8), Data("new".utf8)])
        viewModel.startVoice()
        await viewModel.finishVoice()
        let caption = viewModel.hint
        viewModel.startVoice()
        viewModel.hint = caption
        XCTAssertTrue(viewModel.holdsTake)
        await viewModel.finishVoice()
        XCTAssertEqual(transcriber.sent, [Data("old".utf8), Data("new".utf8)])
        XCTAssertEqual(viewModel.draft, "tea with Sam")
    }

    func testTheAccountsServiceDownOnADictationSaysSo() async {
        let viewModel = chat(TurnsAway([Self.turnedAway[2].1]))
        viewModel.startVoice()
        await viewModel.finishVoice()
        XCTAssertTrue(viewModel.hint?.text.hasPrefix(
            "MiraNote's sign-in service isn't answering right now. Try again shortly.") == true)
    }
}
