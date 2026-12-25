import MiraNoteKit
import SwiftUI

// MARK: - Background color sheet, Mira chat (06), result sheet (07), dictation

extension CanvasScene {
    /// The change waiting for Keep or Revert (screen 07), if any.
    var receipt: MiraReceipt? {
        if case .receipt(let receipt) = mira.phase { return receipt }
        return nil
    }

    // MARK: Custom page color (screen 05 through the sheet of 14 and 20)

    /// Custom and Pick open the shared custom color sheet on the page's
    /// color (the sheet's default when the page has none); Pick goes
    /// straight to the eyedropper.
    func openPageColorSheet(_ request: PageColorRequest) {
        let name = editor.memory.backgroundFileName.isEmpty ? editor.memory.pageColorName : ""
        pageColorEdit = PageColorEdit(
            request: request,
            original: editor.pageLook,
            initial: RGBColor(Palette.color(named: name.isEmpty ? "#F6F4E8" : name))
        )
    }

    /// Over the dock, 14 above the composer's slot as on 14 and 20; it rides
    /// the keyboard while HEX is typed. Every change previews on the page.
    @ViewBuilder var pageColorSheet: some View {
        if let edit = pageColorEdit {
            CustomColorSheet(
                title: "Custom page color",
                subtitle: "Choose a shade, or sample it from your memory.",
                initial: edit.initial,
                idPrefix: "background.colorSheet",
                onLiveChange: { editor.setPageColor($0.hex, recordingUndo: false) },
                onApply: { color in
                    // The color shown is the one applied, previewed or not.
                    editor.setPageColor(color.hex, recordingUndo: false)
                    closePageColorSheet(keeping: true)
                },
                onCancel: { closePageColorSheet(keeping: false) },
                snapshot: editor.pageSnapshot,
                picksOnAppear: edit.request == .pick
            )
            .padding(.horizontal, Metrics.chromeInset)
            .transition(.offset(y: 20).combined(with: .opacity))
        }
    }

    /// Apply keeps the previewed color as one undo step; cancel (a swipe
    /// down, a tap outside) puts the page back as it was.
    func closePageColorSheet(keeping: Bool) {
        guard let edit = pageColorEdit else { return }
        if keeping {
            editor.commitPagePreview(from: edit.original)
        } else {
            editor.discardPagePreview(from: edit.original)
        }
        withAnimation(.easeOut(duration: 0.2)) { pageColorEdit = nil }
    }

    var miraChat: some View {
        MiraChatOverlay(
            prompt: $miraPrompt,
            caret: $miraCaret,
            focus: $miraFocus,
            dictation: miraDictation,
            caption: miraNotice,
            canSend: miraCanSend,
            onUndo: editor.undo,
            undoEnabled: editor.canUndo,
            onSend: sendMiraPrompt,
            onQuickAction: { action in
                closeMiraChat()
                mira.askQuickAction(action, editor: editor)
            },
            onClose: closeMiraChat,
            onMic: tapMiraMic,
            onCancel: cancelMiraDictation,
            onFinish: finishMiraDictation,
            onSystemStop: stopMiraDictationForBackground
        )
    }

    /// The take as the question box shows it: listening from the tap (the
    /// mic may still be coming up), then its words on their way.
    var miraDictation: ComposerDictation {
        if let since = miraSince, miraListening || startingMic == .mira { return .listening(since: since) }
        return miraTakesOut > 0 ? .writingDown : .idle
    }

    /// Send waits while a take is out: the question would go without the
    /// spoken words, which would land later as a stale draft (#261).
    var miraCanSend: Bool {
        !mira.isWorking && miraDictation == .idle
    }

    /// Why the composer's Send waits, the chat closed on a take still being
    /// written down: its words join the draft when they land, so a send
    /// before then would leave them behind as a stale draft (#261).
    var miraGoNote: String? {
        miraTakesOut > 0 ? String(appCopy: "Writing it down...") : nil
    }

    /// The composer at rest, tapped. With one text block selected (21) it
    /// reads "Ask Mira to refine...", the writing chat box's words, and does
    /// what they say: the block's writing opens again, as a tap on the block
    /// opens it, with the caret in that box, where Send rewrites the block
    /// (F6B) -- while Mira is idle. Anything else, her card showing among
    /// them, opens the chat (P2). TestFlight 1.0(14).
    func tapComposer() {
        guard let id = blockToRefineInPlace else { return openMiraChat() }
        editor.startEditingText(id)
        // The box comes with the writing, as the chat's field comes with it.
        Task { @MainActor in writingAskFocus = true }
    }

    /// The selected text block a composer tap refines in place: nothing is
    /// being written, Mira is idle -- no card over the composer (a reply, a
    /// failure, image choices: the tap goes on with that conversation in the
    /// chat), no result waiting for Keep or Revert, no turn running -- no
    /// take beside it, and no draft from the chat waits in the composer (its
    /// tap goes on with the draft in the chat).
    var blockToRefineInPlace: CanvasItem.ID? {
        guard editor.editingTextItemID == nil, !textModeArming, mira.phase == .idle, attachedSound == nil,
              miraPrompt.isEmpty, !mira.isWorking,
              let id = editor.selectedItemID, case .text = editor.item(id)?.content else { return nil }
        return id
    }

    /// Tapping the composer opens the chat with the keyboard up -- unless a
    /// take is still being written down: the box shows it, the field hidden
    /// under it, and the keyboard comes up as its words land.
    func openMiraChat() {
        guard !mira.isWorking else { return }
        miraNotice = nil
        miraChatOpen = true
        Task { @MainActor in if miraDictation == .idle { miraFocus = true } }
    }

    /// Canvas, Done or a tap on the scrim: the draft stays in the composer.
    func closeMiraChat() {
        miraFocus = false
        miraChatOpen = false
        cancelMiraDictation()
    }

    /// Not while a take is still being written down: its words join the
    /// box when they land, and the question is sent with them.
    func sendMiraPrompt() {
        let words = miraPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, miraCanSend else { return }
        closeMiraChat()
        miraPrompt = ""
        mira.ask(words, editor: editor)
    }

    // MARK: Mira Dictation

    /// The mic, tapped: the keyboard goes down and the mic goes live; the
    /// take's words will land where the caret was.
    func tapMiraMic() {
        miraTakeCaret = miraCaret
        miraFocus = false
        // A take the transcriber turned away is sent again, not recorded
        // anew (#311).
        if let held = keptMiraTake {
            heldMiraTake = nil
            miraNotice = nil
            landMiraTake { held }
            return
        }
        startMiraDictation()
    }

    /// The held take, while its caption is still the chat's notice: opening
    /// the chat, a new take or anything else that clears it ends the take.
    var keptMiraTake: Data? {
        guard let held = heldMiraTake, held.caption == miraNotice else { return nil }
        return held.audio
    }

    /// The held take ends when the box's words change under it, as the
    /// writing's does (`dropHeldTake`).
    func dropHeldMiraTake() {
        guard let held = heldMiraTake else { return }
        heldMiraTake = nil
        if miraNotice == held.caption { miraNotice = nil }
    }

    /// The mic goes live. One audio owner at a time -- not while the Voice
    /// tool or text dictation holds the recorder.
    func startMiraDictation() {
        miraFinishWhenLive = false
        guard recorder == nil, !dictating, case .idle = recorderState else { return }
        let newRecorder = recorderFactory()
        recorder = newRecorder
        startingMic = .mira
        miraSince = .now
        Task {
            do {
                // AI consent before the mic, not after the take (#151).
                try await transcription.askToSend()
                try await newRecorder.start()
                // The chat closed while the mic came up: it stops now.
                guard holdsMic(newRecorder) else {
                    _ = try? await newRecorder.stop()
                    return
                }
                startingMic = nil
                miraNotice = nil
                miraListening = true
                // Finished before the mic came up: finish right away.
                if miraFinishWhenLive { finishMiraDictation() }
            } catch {
                // The sheet's Not now lets go of the mic: it still says why.
                if error is AIConsentError { miraNotice = error.localizedDescription }
                guard holdsMic(newRecorder) else { return }
                startingMic = nil
                recorder = nil
                miraNotice = error.localizedDescription
            }
        }
    }

    /// The check: the recorder is let go of (the mic is free for the next
    /// take) and the words land at the question's caret for editing, never
    /// sent.
    func finishMiraDictation() {
        guard miraListening, let recorder else {
            // Still coming up: end it once it is live.
            if recorder != nil { miraFinishWhenLive = true }
            return
        }
        miraFinishWhenLive = false
        self.recorder = nil
        miraListening = false
        landMiraTake { try? await recorder.stop() }
    }

    /// Sends a take (what `audio` gives) and lands its words as
    /// `finishMiraDictation` says.
    private func landMiraTake(_ audio: @escaping () async -> Data?) {
        miraTakesOut += 1
        lastMiraTake = Task {
            let words = await miraWords(audio)
            miraTakesOut -= 1
            guard let words, let landed = DictatedWords.insert(words, into: miraPrompt, at: miraTakeCaret) else {
                return
            }
            miraPrompt = landed.text
            miraCaret = landed.caret
            // A later take lands after these words.
            miraTakeCaret = landed.caret
            if miraChatOpen { miraFocus = true }
        }
    }

    /// The take's words, or nil with the caption saying why.
    private func miraWords(_ audio: () async -> Data?) async -> String? {
        guard let data = await audio(), !data.isEmpty else {
            miraNotice = String(appCopy: "I couldn't catch any words -- try again?")
            return nil
        }
        let transcript: String
        do {
            transcript = try await transcribeAcrossATripAway(data)
        } catch {
            if let backend = error as? BackendError, backend.keepsTheTake {
                heldMiraTake = HeldMiraTake(audio: data, caption: backend.keptTakeCaption)
                miraNotice = backend.keptTakeCaption
            } else {
                miraNotice = String(appCopy: "Couldn't reach the transcriber -- try again?")
            }
            return nil
        }
        let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            miraNotice = String(appCopy: "I couldn't catch any words -- try again?")
            return nil
        }
        // An earlier take's notice stays: a new take clears it as its mic
        // comes up.
        return words
    }

    /// The system ends the take -- the app leaves the foreground (#150) or
    /// the audio is interrupted (#218): a live take ends as if finished, so
    /// its words land in the question (or the caption says why not); a mic
    /// still coming up has recorded nothing and is cancelled.
    func stopMiraDictationForBackground() {
        guard miraListening else {
            cancelMiraDictation()
            return
        }
        stopTakeInBackground {
            finishMiraDictation()
            return lastMiraTake
        }
    }

    /// The x, or the chat closed mid-take: stop the mic quietly, keep
    /// nothing -- also one still coming up, which stops once it is.
    func cancelMiraDictation() {
        miraFinishWhenLive = false
        if startingMic == .mira {
            startingMic = nil
            recorder = nil
            return
        }
        guard miraListening else { return }
        let abandoned = recorder
        recorder = nil
        miraListening = false
        Task { _ = try? await abandoned?.stop() }
    }

    #if DEBUG
    /// -UITEST only: the drop-zone phases, readable by XCUITest.
    @ViewBuilder var dropZoneTrailProbe: some View {
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            Text(dropZoneTrail.joined(separator: ","))
                .font(.system(size: 1))
                .opacity(0.01)
                .frame(width: 1, height: 1)
                .accessibilityIdentifier("canvas.deleteZone.trail")
        }
    }
    #endif
}

/// A custom page color being chosen: which entry opened it, the page as it
/// was (for cancel) and the color the sheet starts on.
struct PageColorEdit {
    let request: PageColorRequest
    let original: CanvasViewModel.PageLook
    let initial: RGBColor
}

extension CanvasViewModel {
    /// The page as a picture, for the custom color sheet's eyedropper.
    func pageSnapshot() -> UIImage? {
        let renderer = ImageRenderer(content: StaticPageView(
            memory: memory, designWidth: MiraNoteConfig.pageWidth, showsSound: false
        ))
        renderer.scale = 2
        return renderer.uiImage
    }
}
