import Foundation
import Observation

/// Hold-to-talk progress in the chat composer.
public enum ChatVoiceState: Equatable, Sendable {
    case idle
    case recording(since: Date)
    case transcribing
}

/// A one-line note above the composer: why a voice clip or a photo did not
/// land the way the user expected.
public struct ChatHint: Equatable, Sendable {
    public let text: String
    /// The fix is in iOS Settings (microphone access was turned off).
    public let opensSettings: Bool
    /// Why the mic's take brought no words: the mic says it to VoiceOver
    /// too (#292). A photo's hint is not the mic's.
    public let aboutATake: Bool

    public init(text: String, opensSettings: Bool = false, aboutATake: Bool = false) {
        self.text = text
        self.opensSettings = opensSettings
        self.aboutATake = aboutATake
    }

    // Computed, so each hint reads in the language chosen when it shows.
    public static var noWords: ChatHint {
        ChatHint(text: String(appCopy: "I couldn't catch any words -- try again?"), aboutATake: true)
    }
    public static var transcriberUnreachable: ChatHint {
        ChatHint(text: String(appCopy: "Couldn't reach the transcriber -- try again?"), aboutATake: true)
    }
    public static var photoUnseen: ChatHint {
        ChatHint(text: String(appCopy: "Mira couldn't look at that photo -- she answered from your words."))
    }
    public static var photoNotLoaded: ChatHint {
        ChatHint(text: String(appCopy: "That photo couldn't be loaded. Try another?"))
    }
}

/// A photo staged in the composer; the id lets the view decode its
/// thumbnail once.
public struct StagedPhoto: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let data: Data
}

/// Drives the MiraNote AI conversation: holds the transcript, sends the user's
/// message, and appends the assistant's reply. Seeded once with the text the
/// user typed on Home.
///
/// The composer can also dictate into the draft (tap the mic, then finish:
/// the transcript lands at the caret for editing, it is never sent) and
/// stage photos.
/// The chat backend is text-only, so a staged photo is described by the image
/// service and the description rides with the message as "(photo) ..." --
/// the same convention `ChatNote(page:)` uses for photos on a page.
@MainActor
@Observable
public final class ChatViewModel {
    public static let maxStagedImages = 4

    public private(set) var messages: [ChatMessage] = []
    public var draft = ""
    public private(set) var isResponding = false
    // internal(set): ChatViewModel+Photos.swift stages and loads them.
    public internal(set) var staged: [StagedPhoto] = []
    public var stagedImages: [Data] { staged.map(\.data) }
    /// Picks still loading (iCloud originals): Send waits for them, each
    /// shows a placeholder that can remove it.
    public internal(set) var loadingPicks: [UUID] = []
    public var loadingImages: Int { loadingPicks.count }
    /// Picks that arrived while one picked before them still loads.
    @ObservationIgnored var arrivedPicks: [UUID: Data?] = [:]
    /// The batch (one picker pick) each loading pick came in.
    @ObservationIgnored var pickBatches: [UUID: UUID] = [:]
    public private(set) var voice: ChatVoiceState = .idle
    public var hint: ChatHint?
    /// The last reply failed: its message and photos, sent again by
    /// `retry()`, and the failure reply that offers it.
    public struct FailedTurn: Sendable {
        let text: String
        let images: [Data]
        public let reply: ChatMessage.ID
    }

    public private(set) var failedTurn: FailedTurn?

    private let service: ChatService
    private let studio: ImageStudioService
    private let transcription: VoiceTranscriptionService
    private let makeRecorder: @MainActor () -> AudioRecording
    let imageStore: ImageFileStore
    /// How long the photos' descriptions may hold a message (all of them
    /// together, as the canvas caps its look at the page).
    private let describeTimeout: Duration
    /// How long one pick may load before it counts as failed: an iCloud
    /// original that never arrives must not hold Send for good.
    let pickTimeout: Duration
    /// Selects the user's own pages to ground each message in (journal
    /// mode). Injected by the screen that owns the library.
    private let notesForMessage: (String) -> [ChatNote]
    private var sessionID: String?
    private var didSeed = false
    private var recorder: AudioRecording?
    private var heldTake: (audio: Data, hint: ChatHint)?
    /// Resolves to whether the mic actually started; a release can come
    /// before it has.
    private var recorderStart: Task<Bool, Never>?

    public init(
        service: ChatService,
        studio: ImageStudioService,
        transcription: VoiceTranscriptionService,
        makeRecorder: @escaping @MainActor () -> AudioRecording,
        imageStore: ImageFileStore,
        describeTimeout: Duration = .seconds(8),
        pickTimeout: Duration = .seconds(20),
        notesForMessage: @escaping (String) -> [ChatNote] = { _ in [] }
    ) {
        self.service = service
        self.studio = studio
        self.transcription = transcription
        self.makeRecorder = makeRecorder
        self.imageStore = imageStore
        self.describeTimeout = describeTimeout
        self.pickTimeout = pickTimeout
        self.notesForMessage = notesForMessage
    }

    public var canSend: Bool {
        let hasWords = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // A take being written down holds Send: the message would go
        // without the spoken words.
        return (hasWords || !staged.isEmpty) && !isResponding && loadingImages == 0 && voice == .idle
    }

    public var canStageMoreImages: Bool { staged.count + loadingImages < Self.maxStagedImages }

    /// Send the first message exactly once (the Home hand-off text).
    public func seedIfNeeded(_ text: String?) async {
        guard !didSeed else { return }
        didSeed = true
        if let text { await send(text) }
    }

    public func sendDraft() async {
        // Return reaches here even while the Send pill is disabled: a second
        // message mid-answer would go out without the session and start a
        // new one. The draft stays for when Mira has answered.
        guard canSend else { return }
        let text = draft
        let images = stagedImages
        draft = ""
        staged = []
        await send(text, images: images)
    }

    public func send(_ text: String, images: [Data] = []) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // One message at a time (the quick chips come here directly): a
        // second one mid-answer would go out without the session.
        guard !trimmed.isEmpty || !images.isEmpty, !isResponding else { return }
        failedTurn = nil
        let fileNames = images.compactMap { try? imageStore.save($0, id: UUID()) }
        messages.append(ChatMessage(role: .user, text: trimmed, imageFileNames: fileNames))
        isResponding = true
        defer { isResponding = false }
        // AI consent and sign-in before the photos are looked at (#151,
        // api #95): describing never asks, so a photo in the first message
        // would otherwise go out as one Mira could not see.
        if !images.isEmpty {
            do {
                try await service.askToSend()
            } catch {
                messages.append(ChatMessage(role: .assistant, text: error.localizedDescription))
                return
            }
        }
        let summaries = await describe(images)
        let outgoing = withPhotoDescriptions(trimmed, summaries: summaries)
        // Pages are searched with words the user said or a photo showed --
        // never with the app's own "could not look at" line.
        let query = trimmed.isEmpty ? summaries.filter { !$0.isEmpty }.joined(separator: "\n") : trimmed
        let notes = query.isEmpty ? [] : notesForMessage(query)
        do {
            let reply: ChatReply
            do {
                reply = try await service.reply(to: outgoing, sessionID: sessionID, notes: notes)
            } catch let error as BackendError where sessionID != nil && error.isUnknownSession {
                // The server forgot the session (idle TTL or a restart,
                // #281): start a new one with this message, once.
                sessionID = nil
                reply = try await service.reply(to: outgoing, sessionID: nil, notes: notes)
            }
            sessionID = reply.sessionID
            messages.append(ChatMessage(
                role: .assistant,
                text: reply.text,
                pageDraft: reply.pageDraft
            ))
        } catch {
            let detail = (error as? LocalizedError)?.errorDescription
                ?? String(appCopy: "Something went wrong. Try again in a moment.")
            let failure = ChatMessage(role: .assistant, text: detail)
            messages.append(failure)
            failedTurn = FailedTurn(text: trimmed, images: images, reply: failure.id)
        }
    }

    /// Sends the failed message again, in its place: the message and the
    /// failure reply go, and the message goes out as it was first sent.
    public func retry() async {
        guard let failedTurn, !isResponding,
              let reply = messages.firstIndex(where: { $0.id == failedTurn.reply }), reply > 0 else { return }
        // A hint from the failed try (a photo Mira could not look at) goes,
        // as typing would clear it: the photos are looked at again.
        hint = nil
        // Its photos go out again, saved anew with the new message.
        for fileName in messages[reply - 1].imageFileNames { imageStore.delete(fileName: fileName) }
        messages.removeSubrange((reply - 1)...reply)
        await send(failedTurn.text, images: failedTurn.images)
    }

    /// One "(photo) <description>" line per photo, then the user's words.
    /// A photo the service could not describe (or not within the cap) still
    /// says it is there, and the user is told Mira did not see it.
    private func withPhotoDescriptions(_ text: String, summaries: [String]) -> String {
        guard !summaries.isEmpty else { return text }
        var lines: [String] = []
        for summary in summaries {
            if summary.isEmpty {
                lines.append("(photo) a photo Mira could not look at")
                hint = .photoUnseen
            } else {
                lines.append("(photo) " + summary)
            }
        }
        if !text.isEmpty { lines.append(text) }
        return lines.joined(separator: "\n")
    }

    /// The photos' descriptions in pick order, looked at side by side; any
    /// not back within `describeTimeout` (or failed) is "".
    private func describe(_ images: [Data]) async -> [String] {
        guard !images.isEmpty else { return [] }
        let studio = self.studio
        let cap = describeTimeout
        var summaries = Array(repeating: "", count: images.count)
        await withTaskGroup(of: (Int, String)?.self) { group in
            for (index, image) in images.enumerated() {
                group.addTask {
                    let summary = (try? await studio.describe(image: image)) ?? ""
                    return (index, summary.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            // Vision takes seconds; never hold a message hostage longer.
            group.addTask {
                try? await Task.sleep(for: cap)
                return nil
            }
            var pending = images.count
            while pending > 0, let next = await group.next() {
                // nil: the cap ran out first.
                guard let described = next else { break }
                summaries[described.0] = described.1
                pending -= 1
            }
            group.cancelAll()
        }
        return summaries
    }

    // MARK: - Voice

    /// Adds dictated words to the draft at `caret` (a UTF-16 offset; nil:
    /// after the last word) for the user to edit before sending. Returns
    /// the caret just after them, or nil when there were no words.
    @discardableResult
    public func insertTranscript(_ transcript: String, at caret: Int? = nil) -> Int? {
        guard let landed = DictatedWords.insert(transcript, into: draft, at: caret) else { return nil }
        draft = landed.text
        return landed.caret
    }

    /// The mic opens.
    public func startVoice() {
        guard voice == .idle else { return }
        hint = nil
        let recorder = makeRecorder()
        self.recorder = recorder
        voice = .recording(since: Date())
        recorderStart = Task {
            do {
                // AI consent before the mic, not after the take (#151).
                try await transcription.askToSend()
                try await recorder.start()
                return true
            } catch {
                hint = ChatHint(
                    text: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                    opensSettings: (error as? RecordingError) == .microphonePermissionDenied,
                    aboutATake: true
                )
                // Only this take ends here: one cancelled and started again
                // meanwhile is a newer take, recording on its own mic.
                if case .recording = voice, self.recorder.map({ $0 as AnyObject }) === (recorder as AnyObject) {
                    voice = .idle
                    self.recorder = nil
                }
                return false
            }
        }
    }

    /// A take the transcriber answered with a 429 or 503, kept so the next
    /// tap of the mic sends it again (`finishVoice`) instead of recording
    /// a new one (#311).
    /// It lives as long as its hint does: typing, sending, a new take or
    /// anything else that clears the hint drops it too, so the screen never
    /// offers a resend its caption does not say.
    public var holdsTake: Bool { keptTake != nil }

    private var keptTake: Data? {
        guard let held = heldTake, held.hint == hint else { return nil }
        return held.audio
    }

    /// Finish: transcribe and put the words in the draft at `caret`.
    /// Returns the caret just after them, or nil when none landed. A
    /// recording in progress is always the one sent; only with none, a
    /// take held is sent again.
    @discardableResult
    public func finishVoice(at caret: Int? = nil) async -> Int? {
        guard case .recording = voice, let recorder else {
            guard voice == .idle, let held = keptTake else { return nil }
            hint = nil
            voice = .transcribing
            defer { voice = .idle }
            return await land(held, at: caret)
        }
        self.recorder = nil
        voice = .transcribing
        defer { voice = .idle }
        let started = await recorderStart?.value ?? false
        recorderStart = nil
        // A failed start already said why.
        guard started else { return nil }
        guard let audio = try? await recorder.stop(), !audio.isEmpty else {
            hint = .noWords
            return nil
        }
        return await land(audio, at: caret)
    }

    private func land(_ audio: Data, at caret: Int?) async -> Int? {
        let transcript: String
        do {
            transcript = try await transcription.transcribe(audio: audio, filename: "chat-dictation.m4a")
            heldTake = nil
        } catch {
            if let backend = error as? BackendError, backend.keepsTheTake {
                let kept = ChatHint(text: backend.keptTakeCaption, aboutATake: true)
                heldTake = (audio, kept)
                hint = kept
            } else {
                heldTake = nil
                hint = .transcriberUnreachable
            }
            return nil
        }
        guard let landed = insertTranscript(transcript, at: caret) else {
            hint = .noWords
            return nil
        }
        return landed
    }

    /// Cancel (x), or the chat closed or the app left: stop the mic
    /// quietly, keep nothing.
    public func cancelVoice() {
        guard case .recording = voice, let recorder else { return }
        self.recorder = nil
        voice = .idle
        let start = recorderStart
        recorderStart = nil
        Task {
            guard await start?.value == true else { return }
            _ = try? await recorder.stop()
        }
    }
}
