import Foundation
import MiraNoteKit
import SwiftUI
import UIKit

// MARK: - Dictation

/// Where a writing take's words go.
enum DictationInto {
    /// The block being written, at its caret: the mic on its edge.
    case block
    /// The chat box, as what to ask Mira: the box's own mic. Never sent
    /// on its own.
    case ask
}

/// A take the transcriber answered with a 429 or 503, kept for its mic's
/// next tap (#311): the block it was for, which mic, and the caption that
/// says so. It counts only while that caption is up for that mic in that
/// block (`CanvasScene.keptTake`), so it ends with the caption.
struct HeldTake {
    let audio: Data
    let id: CanvasItem.ID
    let into: DictationInto
    let caption: String
}

/// A Mira chat take kept the same way, for as long as `caption` is the
/// chat's notice.
struct HeldMiraTake {
    let audio: Data
    let caption: String
}

/// Where the writer is, as `CanvasScene.writerPlace` reads it: the box's
/// words, landing, take the caret only if it is unchanged since the take
/// was let go of (#292).
struct WriterPlace: Equatable {
    let caret: CanvasItem.ID?
    let inBox: Bool
    let block: TextBlock?
    let selection: NSRange?
    let row: TextTool?
    let blockTake: ComposerDictation
}

extension CanvasScene {
    /// A writing mic, tapped: it goes live, its words for `into`. A take
    /// already finished and being written down is not live: a tap records
    /// a new take.
    func tapDictation(into: DictationInto) {
        // A live voice take owns the recorder slot: the mic never takes it
        // over (or its finish would transcribe the take into the block).
        // An armed Voice tool holds nothing yet.
        if case .recording = recorderState {
            showHint(String(appCopy: "Stop the voice recording first."), about: into)
            return
        }
        guard !dictating, recorder == nil else { return }
        dictationInto = into
        // A take the transcriber turned away is sent again, not recorded
        // anew (#311), while its caption is up in its block.
        if let held = keptTake, held.into == into {
            heldTake = nil
            dictationHint = nil
            writeDown { held.audio }
            return
        }
        // The caret leaves the chat box: under the box's own take its field
        // is hidden, and the block's words land at the block's caret.
        writingAskFocus = false
        startDictation()
    }

    /// The held take, while its caption is still what the mic shows and the
    /// writer is still in its block.
    var keptTake: HeldTake? {
        guard let held = heldTake, held.caption == dictationHint, held.into == dictationHintMic,
              held.id == editor.editingTextItemID else { return nil }
        return held
    }

    /// The caption over the rows says why, and VoiceOver hears it as the
    /// value of the mic it is about (#292): a take's on its own mic; a
    /// rewrite's (the free limit among them) on the box's, the Mira
    /// composer whose Send asks for rewrites.
    func showHint(_ hint: String, about mic: DictationInto) {
        dictationHint = hint
        dictationHintMic = mic
    }

    /// Ends a dictation that lost its editing session (keyboard dismissed,
    /// editing finished, the editor left): stop the mic quietly,
    /// keep nothing -- also one still coming up, which stops once it is.
    func cancelDictationIfNeeded() {
        if startingMic == .text {
            startingMic = nil
            recorder = nil
            endDeferredWriting()
            return
        }
        guard dictating else { return }
        let abandoned = recorder
        recorder = nil
        dictating = false
        Task { _ = try? await abandoned?.stop() }
        endDeferredWriting()
    }

    /// The system ends the take -- the app leaves the foreground (#148) or
    /// the audio is interrupted (#218): a live take ends as if finished, so
    /// what it recorded lands (or the caption says why not); a mic still
    /// coming up has recorded nothing and is cancelled.
    func stopDictationForBackground() {
        guard dictating else {
            cancelDictationIfNeeded()
            return
        }
        stopTakeInBackground {
            stopDictation()
            return lastTake
        }
    }

    /// iOS suspends the app seconds after it leaves: ask for time to stop
    /// the take (`stop`, which returns its task) and send it, until its
    /// words land or time is up. Both mics (#148, #150).
    func stopTakeInBackground(_ stop: () -> Task<Void, Never>?) {
        let app = UIApplication.shared
        var assertion = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard assertion != .invalid else { return }
            app.endBackgroundTask(assertion)
            assertion = .invalid
        }
        assertion = app.beginBackgroundTask(withName: "dictation take", expirationHandler: end)
        let take = stop()
        Task {
            await take?.value
            end()
        }
    }

    /// The writing's end waited for a live take that then ended without
    /// words (cancelled, or its mic never came up): once the earlier words
    /// have landed, the writing ends now -- still on their way, they end it.
    private func endDeferredWriting() {
        guard doneWaiting != nil, pendingTakes.isEmpty else { return }
        finishWaitingDone(caught: true)
    }

    /// Whether `candidate` still holds the recorder slot (a cancel while it
    /// came up let go of it).
    func holdsMic(_ candidate: AudioRecording) -> Bool {
        recorder.map { $0 as AnyObject } === (candidate as AnyObject)
    }

    /// The sound tool and dictation never share the recorder slot (guarded
    /// on both entry points).
    func startDictation() {
        guard recorder == nil else { return }
        dictationHint = nil
        let into = dictationInto
        let newRecorder = recorderFactory()
        recorder = newRecorder
        startingMic = .text
        dictationSince = .now
        Task {
            do {
                // AI consent before the mic, not after the take (#151).
                try await transcription.askToSend()
                try await newRecorder.start()
                guard holdsMic(newRecorder) else {
                    _ = try? await newRecorder.stop()
                    return
                }
                startingMic = nil
                dictating = true
            } catch {
                // The sheet's Not now lets go of the mic: it still says why.
                if error is AIConsentError { showHint(error.localizedDescription, about: into) }
                guard holdsMic(newRecorder) else { return }
                startingMic = nil
                recorder = nil
                showHint(error.localizedDescription, about: into)
                endDeferredWriting()
            }
        }
    }

    /// The check: transcribe (:8005) and put the words at the caret of the
    /// block being edited, inside its session like typing. Words never land after the session ends:
    /// ending the writing waits for them ("Writing it down...",
    /// `endTextEditing`); a session that ends or moves on drops them. The
    /// take stops being live here, as the recorder is let go of: its words
    /// on their way are `writingDown`, and the mic is free for the next take.
    func stopDictation() {
        // A mic still coming up is let go of here (its start then stops
        // it): no stale claim left for a later cancel to act on.
        if startingMic == .text { startingMic = nil }
        dictating = false
        guard let recorder else { return }
        self.recorder = nil
        writeDown { try? await recorder.stop() }
    }

    /// Sends a take (what `audio` gives, its recording stopped or a held
    /// one) and writes its words down, as `stopDictation` says.
    private func writeDown(_ audio: @escaping () async -> Data?) {
        let id = editor.editingTextItemID
        dictationTarget = id
        // A take spoken while an earlier one of the same session is still
        // written down queues behind it: both land, in the order spoken.
        let take = UUID()
        pendingTakes.append(take)
        let into = dictationInto
        if into == .ask { askTakes.insert(take) }
        // Where the writer is as the box's take is let go of: its words
        // take the caret only if the writer is still there (#292).
        let place = into == .ask ? writerPlace : nil
        // The writing's end waited for this take to be let go of: its words
        // get the whole wait from here.
        if doneWaiting != nil {
            doneWaiting = nil
            waitForWordsThenEnd()
        }
        let earlier = lastTake
        lastTake = Task {
            let words = await transcribe(audio, for: id, into: into)
            await earlier?.value
            let queued = pendingTakes.contains(take)
            pendingTakes.removeAll { $0 == take }
            askTakes.remove(take)
            guard let id, queued, dictationTarget == id, editor.editingTextItemID == id else { return }
            if let words {
                switch into {
                case .block: append(words, to: id)
                case .ask: ask(words, withTheCaret: writerPlace == place)
                }
            }
            // The last take on its way lets go of the block (and Done).
            guard pendingTakes.isEmpty else { return }
            dictationTarget = nil
            if doneWaiting != nil { finishWaitingDone(caught: words != nil) }
        }
    }

    /// The take's words, or nil with the caption saying why -- a silent
    /// return looked like a dead feature -- by the take's own mic.
    private func transcribe(
        _ audio: () async -> Data?, for id: CanvasItem.ID?, into: DictationInto
    ) async -> String? {
        guard let data = await audio(), !data.isEmpty else {
            showHint(String(appCopy: "I couldn't catch any words -- try again?"), about: into)
            return nil
        }
        guard id != nil else {
            showHint(String(appCopy: "Tap a text block first, then dictate."), about: into)
            return nil
        }
        // The words before the caret go only with the context upload, off
        // unless the build turns it on (MIRANOTE_DICTATION_CONTEXT_UPLOAD):
        // off, the page is not read for them.
        let history = into == .block && MiraNoteConfig.Dictation.uploadsContext
            ? id.flatMap { editor.dictationHistory(itemID: $0, caret: blockCaret($0)) } : nil
        let transcript: String
        do {
            transcript = try await transcribeAcrossATripAway(data, history: history)
        } catch {
            if let backend = error as? BackendError, backend.keepsTheTake {
                // Kept only if the writer is still in the block it was for:
                // the hint shows wherever the caret is now.
                if let id, id == editor.editingTextItemID {
                    heldTake = HeldTake(audio: data, id: id, into: into, caption: backend.keptTakeCaption)
                    showHint(backend.keptTakeCaption, about: into)
                } else {
                    showHint(backend.localizedDescription, about: into)
                }
            } else {
                showHint(String(appCopy: "Couldn't reach the transcriber -- try again?"), about: into)
            }
            return nil
        }
        let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            showHint(String(appCopy: "I couldn't catch any words -- try again?"), about: into)
            return nil
        }
        return words
    }

    /// The take's transcript, or the error. A trip away cuts the request
    /// off (the app is suspended): the take is sent once more back in the
    /// foreground, still in its place. Both mics (#148, #150).
    func transcribeAcrossATripAway(_ data: Data, history: String? = nil) async throws -> String {
        let trips = leftForeground
        let away = { UIApplication.shared.applicationState != .active || leftForeground != trips }
        let sentAway = away()
        do {
            return try await transcription.transcribe(audio: data, filename: "dictation.m4a", history: history)
        } catch {
            guard sentAway || away() else { throw error }
            await backInForeground()
            return try await transcription.transcribe(audio: data, filename: "dictation.m4a", history: history)
        }
    }

    private func backInForeground() async {
        guard UIApplication.shared.applicationState != .active else { return }
        for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
            return
        }
    }

    /// Words are on their way for the block being written (or its chat
    /// box).
    var writingDown: Bool { dictationTarget != nil && dictationTarget == editor.editingTextItemID }

    /// The writing ends: the chat box's words, spoken or on their way, have
    /// nowhere to land, and only the block's take holds the end (Done
    /// waits for the block's words, never the box's).
    func dropAskTakes() {
        if dictationInto == .ask, dictating || startingMic == .text { cancelDictationIfNeeded() }
        pendingTakes.removeAll { askTakes.contains($0) }
        askTakes = []
        if pendingTakes.isEmpty { dictationTarget = nil }
    }

    /// Words are on their way to `into`.
    func writingDown(into: DictationInto) -> Bool {
        writingDown && pendingTakes.contains { askTakes.contains($0) == (into == .ask) }
    }

    /// Done while the words are on their way: the session stays open until
    /// they land (then Done completes), or for at most `doneWaitCap` -- then
    /// it ends without them, an empty block going as usual.
    func waitForWordsThenEnd() {
        guard doneWaiting == nil else { return }
        let wait = UUID()
        doneWaiting = wait
        Task {
            try? await Task.sleep(for: Self.doneWaitCap)
            guard doneWaiting == wait else { return }
            dictationTarget = nil
            finishWaitingDone(caught: false)
        }
    }

    static let doneWaitCap: Duration = .seconds(10)

    /// Ends the writing, then does what the tap that asked for it does
    /// (deselect, select another element), if a tap did.
    private func finishWaitingDone(caught: Bool) {
        // A take still live keeps recording: the writing ends once it is
        // finished and its words land. No cap runs while it listens.
        if dictating || startingMic == .text {
            doneWaiting = UUID()
            if !caught { flashHint("Couldn't catch those words.") }
            return
        }
        doneWaiting = nil
        let then = afterWritingDown
        afterWritingDown = nil
        endTextEditing()
        // A take started meanwhile is waited for too: the tap's own action
        // follows once its words land.
        if doneWaiting != nil {
            afterWritingDown = then
        } else {
            then?()
        }
        if !caught { flashHint(String(appCopy: "Couldn't catch those words.")) }
    }

    /// The words join the chat box's, after them. With the caret, it moves
    /// into the box to edit them before Send; without it, the caret stays
    /// where the writer is and the words wait in the box (#292).
    private func ask(_ words: String, withTheCaret: Bool) {
        guard let landed = DictatedWords.insert(words, into: writingAsk, at: nil) else { return }
        writingAsk = landed.text
        if withTheCaret { writingAskFocus = true }
    }

    /// The block's caret (the end of its selection) as a UTF-16 offset, or
    /// nil when its field has none. The block's field keeps its selection
    /// while the chat box has the caret; one showing other words is not
    /// this block's.
    private func blockCaret(_ id: CanvasItem.ID) -> Int? {
        guard case .text(let block) = editor.item(id)?.content else { return nil }
        return WrittenSelection.field.flatMap { field -> Int? in
            guard WrittenSelection.words(of: field) == block.text,
                  let selection = WrittenSelection.selection(of: field) else { return nil }
            return selection.range.location + selection.range.length
        }
    }

    /// Where the writer is while writing: which field has the caret, the
    /// block (its words and style), its selection, the open row, and the
    /// block mic's take. Typing, a tap in the block, a tool or the block
    /// mic all change it. The app's own move of the caret back to the
    /// block, as the box's take starts, comes before the take is let go
    /// of, so it never reads as the writer's.
    private var writerPlace: WriterPlace {
        WriterPlace(
            caret: textFocus,
            inBox: writingAskFocus,
            block: editingBlock,
            selection: WrittenSelection.field.flatMap { WrittenSelection.selection(of: $0)?.range },
            row: textRow,
            blockTake: writingDictation(into: .block)
        )
    }

    /// The words land at the block's caret (after its last word when its
    /// field has none), and the caret moves just after them.
    private func append(_ words: String, to id: CanvasItem.ID) {
        guard case .text(let block) = editor.item(id)?.content else { return }
        guard let landed = DictatedWords.insert(words, into: block.text, at: blockCaret(id)) else { return }
        editor.setText(itemID: id, to: landed.text)
        editor.noteDictationInsertion(itemID: id, text: landed.text, words: words)
        // Grow the box to the new text like typing does, or the dictated
        // words land clipped below the fold and read as "nothing happened."
        remeasureEditedText(id)
        // Once the field shows the new words.
        Task { @MainActor in WrittenSelection.select(NSRange(location: landed.caret, length: 0), in: landed.text) }
    }
}
