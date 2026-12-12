import Foundation
import Observation

/// Whether the writer agreed to send page content to the AI providers
/// (#151, App Store Review Guideline 5.1.2(i)). Kept in the settings'
/// defaults (`AppSettings.storeDefaults`).
///
/// Nothing is sent before `isGranted`: the services `ServiceContainer.asking`
/// wraps ask first. `permit()` shows the "How Mira uses AI" sheet through
/// `present` and waits for the answer; the sheet calls `answer(_:)`. "Not
/// now" is not remembered: the next AI action asks again.
@MainActor
@Observable
public final class AIConsent {
    /// The app's one instance. A UI test starts consented, so suites that
    /// are not about this sheet are never stopped by it -- unless it
    /// launches with `-AI-CONSENT-ASK`, or withdrew before its own relaunch.
    public static let shared: AIConsent = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITEST") {
            return AIConsent(defaults: AppSettings.storeDefaults,
                             grantedByDefault: !arguments.contains("-AI-CONSENT-ASK"))
        }
        #endif
        return AIConsent(defaults: AppSettings.storeDefaults)
    }()

    enum Key {
        static let granted = "miranote.ai.consent"
        /// The retired "Mood from my words" switch (#206): wiped at launch.
        static let moodFromWords = "miranote.ai.moodFromWords"
    }

    @ObservationIgnored private let defaults: UserDefaults

    public private(set) var isGranted: Bool {
        didSet { defaults.set(isGranted, forKey: Key.granted) }
    }

    /// The sheet is up, waiting for `answer(_:)`.
    public private(set) var isAsking = false

    /// Requests let through to a service since launch: the UI tests'
    /// ground truth for "Not now sends nothing".
    public private(set) var sentRequests = 0

    /// Shows the sheet. Unset, nobody can answer, so nothing is sent.
    @ObservationIgnored public var present: (@MainActor () -> Void)?

    /// Asked after consent, before an action the writer started (#95): the
    /// sign-in sheet (`Account.permit`). Unset, consent is enough. Saves,
    /// Settings and background work never ask it.
    @ObservationIgnored public var signIn: (@MainActor () async -> Bool)?

    /// Shown when an action the writer started used up a free allowance
    /// (api #95 step 4): the paywall. Unset, the action's error alone says
    /// so. Background work never shows it.
    @ObservationIgnored public var limitReached: (@MainActor (AILimit) -> Void)?

    /// Asked at a free limit before `limitReached`: whether the phone holds
    /// Plus and has just told the server (`PlusStore.syncIfPlus`), as when
    /// the sync after a purchase was lost offline. True, the action is
    /// tried once more. Unset, the limit stands.
    @ObservationIgnored public var syncPlus: (@MainActor () async -> Bool)?

    @ObservationIgnored private var waiting: [CheckedContinuation<Bool, Never>] = []

    public init(defaults: UserDefaults, grantedByDefault: Bool = false) {
        self.defaults = defaults
        isGranted = (defaults.object(forKey: Key.granted) as? Bool) ?? grantedByDefault
        defaults.removeObject(forKey: Key.moodFromWords)
    }

    /// True at once when granted. Otherwise shows the sheet (once for any
    /// number of requests waiting together) and returns its answer.
    public func permit() async -> Bool {
        if isGranted { return true }
        guard let present else { return false }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            if !isAsking {
                isAsking = true
                present()
            }
        }
    }

    /// The sheet's answer: Continue (`true`) is kept, Not now only ends
    /// this ask.
    public func answer(_ granted: Bool) {
        if granted { isGranted = true }
        isAsking = false
        let answered = waiting
        waiting = []
        for continuation in answered { continuation.resume(returning: granted) }
    }

    /// Settings' "Stop sending to AI": the sheet shows again before the
    /// next AI action.
    public func withdraw() {
        isGranted = false
    }

    /// What an action the writer just started needs before anything
    /// leaves the phone: consent, then sign-in. Each asks only if needed;
    /// a Not now on either throws, and only this action is cancelled.
    public func askToSend() async throws {
        guard await permit() else { throw AIConsentError.notNow }
        if let signIn, !(await signIn()) { throw AIConsentError.signedOut }
    }

    /// `askToSend`, counting the request it lets through.
    func clearToSend() async throws {
        try await askToSend()
        sentRequests += 1
    }

    /// `work` once clear to send; a free allowance it finds used up is
    /// tried once more after `syncPlus`, then shows `limitReached`. The
    /// 429 came before anything was counted.
    func send<T>(_ work: () async throws -> T) async throws -> T {
        try await clearToSend()
        do {
            return try await work()
        } catch BackendError.limitReached(let limit) where limit.isFree {
            guard let syncPlus, await syncPlus() else { return try offerPlus(limit) }
        }
        do {
            return try await work()
        } catch BackendError.limitReached(let limit) where limit.isFree {
            return try offerPlus(limit)
        }
    }

    private func offerPlus<T>(_ limit: AILimit) throws -> T {
        limitReached?(limit)
        throw BackendError.limitReached(limit)
    }

    /// For work the writer did not just ask for -- a photo's description:
    /// never shows the sheet.
    func clearToSendQuietly() throws {
        guard isGranted else { throw AIConsentError.notNow }
        sentRequests += 1
    }
}

/// An AI action that did not run because the writer has not agreed yet,
/// or has not signed in (#95).
public enum AIConsentError: Error, LocalizedError, Equatable {
    case notNow
    case signedOut

    public var errorDescription: String? {
        switch self {
        case .notNow:
            return String(appCopy: "Mira needs your OK to use AI. You can turn it on in Settings.")
        case .signedOut:
            return String(appCopy: "Sign in to use Mira's AI. You can sign in from Settings.")
        }
    }

    /// The words for an AI action that stopped on the writer's side rather
    /// than the server's: no consent or sign-in yet, a sign-in that ended,
    /// a used-up allowance (api #95), or a block too long to rewrite -- or
    /// that the AI services' account guard held back, saying why (the
    /// accounts service not answering, the feature paused; api #112,
    /// #118). Retrying at once or rephrasing cannot get past these, so
    /// screens that word other failures their own way say these as they
    /// are. nil for any other failure.
    public static func message(for error: Error) -> String? {
        if let consent = error as? AIConsentError { return consent.errorDescription }
        if let account = error as? AccountError { return account.errorDescription }
        if let backend = error as? BackendError {
            switch backend {
            case .limitReached: return backend.errorDescription
            case .server(let status, let detail): return BackendError.guardMessage(status: status, detail: detail)
            default: return nil
            }
        }
        if let tooLong = error as? RewriteTooLong { return tooLong.errorDescription }
        return nil
    }
}

// MARK: - Services that ask first

public extension ServiceContainer {
    /// These services, each asking `consent` before anything leaves the
    /// phone. A plain cutout and the outline run on the phone in the live
    /// studio (`LiveImageStudioService.cutsLocally`, `.outlinesLocally`) and
    /// pass without asking; mocks are treated the same. Sticker generation
    /// and style transfer are mocks with no backend and stay as they are.
    func asking(_ consent: AIConsent) -> ServiceContainer {
        let live = imageStudio as? LiveImageStudioService
        return ServiceContainer(
            textTransform: AskingTextTransform(base: textTransform, consent: consent),
            voiceTranscription: AskingTranscription(base: voiceTranscription, consent: consent),
            stickerGeneration: stickerGeneration,
            styleTransfer: styleTransfer,
            chat: AskingChat(base: chat, consent: consent),
            imageStudio: AskingImageStudio(
                base: imageStudio, consent: consent,
                localCutout: live?.cutsLocally ?? true,
                localOutline: live?.outlinesLocally ?? true
            )
        )
    }
}

struct AskingTextTransform: TextTransformService {
    let base: TextTransformService
    let consent: AIConsent

    func transform(_ text: String, mode: TextTransformMode, around: TextSurroundings?) async throws -> String {
        try await consent.send { try await base.transform(text, mode: mode, around: around) }
    }

    func rewrite(_ text: String, instruction: String, around: TextSurroundings?) async throws -> String {
        try await consent.send { try await base.rewrite(text, instruction: instruction, around: around) }
    }

    func expand(inserting insert: ExpandInsert) async throws -> String {
        try await consent.send { try await base.expand(inserting: insert) }
    }
}

struct AskingTranscription: VoiceTranscriptionService {
    let base: VoiceTranscriptionService
    let consent: AIConsent

    func transcribe(audio: Data, filename: String) async throws -> String {
        try await consent.clearToSend()
        return try await base.transcribe(audio: audio, filename: filename)
    }

    func transcribe(audio: Data, filename: String, history: String?) async throws -> String {
        try await consent.clearToSend()
        return try await base.transcribe(audio: audio, filename: filename, history: history)
    }

    func askToSend() async throws { try await consent.askToSend() }
}

struct AskingChat: ChatService {
    let base: ChatService
    let consent: AIConsent

    func reply(
        to message: String, sessionID: String?,
        notes: [ChatNote], page: PageContext?
    ) async throws -> ChatReply {
        try await consent.send {
            try await base.reply(to: message, sessionID: sessionID, notes: notes, page: page)
        }
    }

    func askToSend() async throws { try await consent.askToSend() }
}

struct AskingImageStudio: ImageStudioService {
    let base: ImageStudioService
    let consent: AIConsent
    let localCutout: Bool
    let localOutline: Bool

    func prepare() { base.prepare() }

    func askToSend() async throws { try await consent.askToSend() }

    func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data] {
        try await consent.send { try await base.generate(kind: kind, prompt: prompt) }
    }

    func generateStickers(prompt: String) async throws -> StickerGeneration {
        try await consent.send { try await base.generateStickers(prompt: prompt) }
    }

    func cutout(image: Data, target: String?) async throws -> Data {
        let named = !(target ?? "").isEmpty
        if named || !localCutout { try await consent.clearToSend() }
        return try await base.cutout(image: image, target: target)
    }

    func stylize(image: Data, instruction: String) async throws -> Data {
        try await consent.send { try await base.stylize(image: image, instruction: instruction) }
    }

    func outline(image: Data) async throws -> Data {
        if !localOutline { try await consent.clearToSend() }
        return try await base.outline(image: image)
    }

    /// A placed photo is described in the background for Mira's context:
    /// only once granted, never with the sheet.
    func describe(image: Data) async throws -> String {
        try await consent.clearToSendQuietly()
        return try await base.describe(image: image)
    }
}
