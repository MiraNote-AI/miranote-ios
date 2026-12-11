import XCTest
@testable import MiraNoteKit

/// #151: the stored AI consent and the services that ask before anything
/// leaves the phone.
@MainActor
final class AIConsentTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "ai-consent-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// `present` answers at once with `answer`, counting the sheets shown.
    private func consent(answering answer: Bool, shown: @escaping () -> Void = {}) -> AIConsent {
        let consent = AIConsent(defaults: defaults)
        consent.present = { [unowned consent] in
            shown()
            Task { @MainActor in consent.answer(answer) }
        }
        return consent
    }

    /// The `AIConsentError` `body` throws, nil when it goes through.
    private func refusal(_ body: () async throws -> Void) async -> AIConsentError? {
        do {
            try await body()
            return nil
        } catch {
            return error as? AIConsentError
        }
    }

    // MARK: Stored state

    func testAFreshInstallHasNotAgreed() {
        XCTAssertFalse(AIConsent(defaults: defaults).isGranted)
    }

    /// #206: the retired "Mood from my words" switch leaves nothing behind.
    func testTheRetiredMoodSwitchIsWipedAndConsentKept() {
        defaults.set(false, forKey: "miranote.ai.moodFromWords")
        defaults.set(true, forKey: "miranote.ai.consent")
        let consent = AIConsent(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: "miranote.ai.moodFromWords"))
        XCTAssertTrue(consent.isGranted, "consent is not about mood: kept")
    }

    func testContinueIsKeptAcrossLaunches() async {
        let granted = await consent(answering: true).permit()
        XCTAssertTrue(granted)
        XCTAssertTrue(AIConsent(defaults: defaults).isGranted)
    }

    func testNotNowIsNotKept() async {
        var sheets = 0
        let consent = consent(answering: false, shown: { sheets += 1 })
        let first = await consent.permit()
        let second = await consent.permit()
        XCTAssertFalse(first)
        XCTAssertFalse(second)
        XCTAssertEqual(sheets, 2, "Not now: the next action asks again")
        XCTAssertFalse(AIConsent(defaults: defaults).isGranted)
    }

    func testGrantedAsksNothing() async {
        var sheets = 0
        let consent = consent(answering: true, shown: { sheets += 1 })
        _ = await consent.permit()
        _ = await consent.permit()
        XCTAssertEqual(sheets, 1, "the sheet never shows again")
    }

    func testWithdrawAsksAgainAndIsKept() async {
        var sheets = 0
        let consent = consent(answering: true, shown: { sheets += 1 })
        _ = await consent.permit()
        consent.withdraw()
        XCTAssertFalse(AIConsent(defaults: defaults).isGranted, "withdrawn across a relaunch")
        _ = await consent.permit()
        XCTAssertEqual(sheets, 2)
    }

    func testGrantedByDefaultIsOnlyADefault() {
        XCTAssertTrue(AIConsent(defaults: defaults, grantedByDefault: true).isGranted)
        AIConsent(defaults: defaults, grantedByDefault: true).withdraw()
        XCTAssertFalse(AIConsent(defaults: defaults, grantedByDefault: true).isGranted,
                       "a stored withdrawal wins over the default")
    }

    func testNoPresenterSendsNothing() async {
        let consent = AIConsent(defaults: defaults)
        let granted = await consent.permit()
        XCTAssertFalse(granted)
    }

    func testRequestsWaitingTogetherShareOneSheet() async {
        var sheets = 0
        let consent = AIConsent(defaults: defaults)
        consent.present = { sheets += 1 }
        async let first = consent.permit()
        async let second = consent.permit()
        while !consent.isAsking { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(50))
        consent.answer(true)
        let answers = await [first, second]
        XCTAssertEqual(answers, [true, true])
        XCTAssertEqual(sheets, 1)
        XCTAssertFalse(consent.isAsking)
    }

    // MARK: Services that ask

    func testNotNowSendsNothing() async {
        let text = CountingTextTransform()
        let services = ServiceContainer.mock.replacingText(text).asking(consent(answering: false))
        do {
            _ = try await services.textTransform.transform("hi", mode: .polish)
            XCTFail("Not now: no result")
        } catch {
            XCTAssertEqual(error as? AIConsentError, .notNow)
        }
        let calls = await text.calls
        XCTAssertEqual(calls, 0)
    }

    func testContinueSendsAndCounts() async throws {
        let text = CountingTextTransform()
        let consent = consent(answering: true)
        let services = ServiceContainer.mock.replacingText(text).asking(consent)
        _ = try await services.textTransform.transform("hi", mode: .polish)
        _ = try await services.textTransform.transform("hi", mode: .clean)
        let calls = await text.calls
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(consent.sentRequests, 2)
    }

    func testDescribeNeverShowsTheSheet() async {
        var sheets = 0
        let services = ServiceContainer.mock.asking(consent(answering: true, shown: { sheets += 1 }))
        let summary = try? await services.imageStudio.describe(image: MockImageStudioService.tinyPNG)
        XCTAssertNil(summary)
        XCTAssertEqual(sheets, 0, "background work waits for consent, it never asks")
    }

    func testOnPhoneCutoutAndOutlineDoNotAsk() async throws {
        var sheets = 0
        let services = ServiceContainer.mock.asking(consent(answering: false, shown: { sheets += 1 }))
        let image = MockImageStudioService.tinyPNG
        _ = try await services.imageStudio.cutout(image: image, target: nil)
        _ = try await services.imageStudio.outline(image: image)
        XCTAssertEqual(sheets, 0)
        let named = try? await services.imageStudio.cutout(image: image, target: "dog")
        XCTAssertNil(named, "a named cutout goes to the server: it asks")
        XCTAssertEqual(sheets, 1)
    }

    func testAskToSendAsksOnceAndPlainServicesSayYes() async {
        var sheets = 0
        let consent = consent(answering: false, shown: { sheets += 1 })
        let services = ServiceContainer.mock.asking(consent)
        let voice = await refusal { try await services.voiceTranscription.askToSend() }
        let chat = await refusal { try await services.chat.askToSend() }
        let studio = await refusal { try await services.imageStudio.askToSend() }
        XCTAssertEqual([voice, chat, studio], [.notNow, .notNow, .notNow])
        XCTAssertEqual(sheets, 3, "each start asks while not granted")
        XCTAssertEqual(consent.sentRequests, 0, "asking sends nothing")
        let plain = await refusal { try await MockVoiceTranscriptionService().askToSend() }
        XCTAssertNil(plain)
    }

    /// Context (the lexicon and corrections) is only ever built inside
    /// `transcribe`; with consent refused that call is never reached, so
    /// nothing -- audio or context -- leaves the phone.
    func testConsentDeniedNeverReachesTranscriptionSoNoContextIsBuilt() async {
        let spy = SpyTranscription()
        let consent = consent(answering: false)
        let services = ServiceContainer(
            textTransform: MockTextTransformService(), voiceTranscription: spy,
            stickerGeneration: MockStickerGenerationService(), styleTransfer: MockStyleTransferService()
        ).asking(consent)
        _ = try? await services.voiceTranscription.transcribe(audio: Data(), filename: "r.m4a")
        let calls = await spy.calls
        XCTAssertEqual(calls, 0, "denied consent must never reach the base service")
    }

    /// The page text sent as history goes the same way: refused consent
    /// never reaches the base service; given consent forwards it intact.
    func testHistoryOnlyLeavesInsideAConsentedTranscription() async {
        for answer in [false, true] {
            let spy = SpyTranscription()
            let services = ServiceContainer(
                textTransform: MockTextTransformService(), voiceTranscription: spy,
                stickerGeneration: MockStickerGenerationService(), styleTransfer: MockStyleTransferService()
            ).asking(consent(answering: answer))
            _ = try? await services.voiceTranscription.transcribe(audio: Data(), filename: "r.m4a", history: "page")
            let histories = await spy.histories
            XCTAssertEqual(histories, answer ? ["page"] : [], "consent \(answer)")
        }
    }

    func testTheCancelledLinePointsToSettings() {
        XCTAssertEqual(AIConsentError.notNow.errorDescription,
                       "Mira needs your OK to use AI. You can turn it on in Settings.")
    }

    func testLiveStudioReportsWhatRunsOnThePhone() {
        let live = ServiceContainer.live.imageStudio as? LiveImageStudioService
        XCTAssertEqual(live?.cutsLocally, true)
        XCTAssertEqual(live?.outlinesLocally, true)
        XCTAssertEqual(LiveImageStudioService().cutsLocally, false)
        XCTAssertEqual(LiveImageStudioService().outlinesLocally, false)
    }
}

private actor CountingTextTransform: TextTransformService {
    private(set) var calls = 0

    func transform(_ text: String, mode: TextTransformMode, around: TextSurroundings?) async throws -> String {
        calls += 1
        return text
    }

    func rewrite(_ text: String, instruction: String, around: TextSurroundings?) async throws -> String {
        calls += 1
        return text
    }

    func expand(inserting insert: ExpandInsert) async throws -> String {
        calls += 1
        return insert.text
    }
}

private actor SpyTranscription: VoiceTranscriptionService {
    private(set) var calls = 0
    private(set) var histories: [String] = []

    func transcribe(audio: Data, filename: String) async throws -> String {
        calls += 1
        return "transcribed"
    }

    func transcribe(audio: Data, filename: String, history: String?) async throws -> String {
        histories.append(history ?? "")
        return try await transcribe(audio: audio, filename: filename)
    }
}

private extension ServiceContainer {
    func replacingText(_ text: TextTransformService) -> ServiceContainer {
        ServiceContainer(textTransform: text, voiceTranscription: voiceTranscription,
                         stickerGeneration: stickerGeneration, styleTransfer: styleTransfer,
                         chat: chat, imageStudio: imageStudio)
    }
}
