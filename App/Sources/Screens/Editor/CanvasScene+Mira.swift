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
            focus: $miraFocus,
            listening: miraListening,
            // An earlier take's words landing while this press's mic comes
            // up must not swap the mic for Go under the finger.
            pressing: miraPress != nil,
            caption: miraCaption,
            writingDown: miraTakesOut > 0,
            onUndo: editor.undo,
            undoEnabled: editor.canUndo,
            onSend: sendMiraPrompt,
            onQuickAction: { action in
                closeMiraChat()
                mira.askQuickAction(action, editor: editor)
            },
            onClose: closeMiraChat,
            onHoldStart: pressMiraDictation,
            onHoldEnd: releaseMiraDictation,
            onHoldCancel: stopMiraDictationForBackground,
            onToggle: { miraListening ? finishMiraDictation() : startMiraDictation() }
        )
    }

    /// Over the question box: a take listening (it says so before earlier
    /// ones still being written down), the words on their way, or why
    /// nothing landed.
    var miraCaption: String? {
        if miraListening { return String(appCopy: "Listening...") }
        if miraTakesOut > 0 { return String(appCopy: "Writing it down...") }
        return miraNotice
    }

    /// Why the composer's Go waits, the chat closed on a take still being
    /// written down: its words join the draft when they land, so a send
    /// before then would leave them behind as a stale draft (#261).
    var miraGoNote: String? {
        miraTakesOut > 0 ? String(appCopy: "Writing it down...") : nil
    }

    /// The composer at rest, tapped. With one text block selected (21) it
    /// reads "Ask Mira to refine...", the writing chat box's words, and does
    /// what they say: the block's writing opens again, as a tap on the block
    /// opens it, with the caret in that box, where Go rewrites the block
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

    /// Tapping the composer opens the chat with the keyboard up.
    func openMiraChat() {
        guard !mira.isWorking else { return }
        miraNotice = nil
        miraChatOpen = true
        Task { @MainActor in miraFocus = true }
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
        guard !words.isEmpty, !mira.isWorking, miraTakesOut == 0 else { return }
        closeMiraChat()
        miraPrompt = ""
        mira.ask(words, editor: editor)
    }

    // MARK: Mira Dictation (hold to talk)

    /// Touch down on the chat's mic: it goes live unless it already is (a
    /// take being written down is not live: a press records a new one).
    func pressMiraDictation() {
        let live = miraListening
        miraPress = (start: .now, wasLive: live)
        if !live { startMiraDictation() }
    }

    /// Release: a hold ends the take (hold to talk); a quick tap leaves the
    /// mic listening until the next tap -- the way VoiceOver, Voice Control
    /// and Switch Control activate it -- and a tap on a live mic ends it.
    func releaseMiraDictation() {
        guard let press = miraPress else { return }
        miraPress = nil
        if press.wasLive || Date.now.timeIntervalSince(press.start) >= 0.35 { finishMiraDictation() }
    }

    /// The mic goes live. One audio owner at a time -- not while the Voice
    /// tool or text dictation holds the recorder.
    func startMiraDictation() {
        miraFinishWhenLive = false
        guard recorder == nil, !dictating, case .idle = recorderState else { return }
        let newRecorder = recorderFactory()
        recorder = newRecorder
        startingMic = .mira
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
                // A hold let go before the mic came up: finish right away.
                if miraFinishWhenLive { finishMiraDictation() }
            } catch {
                // The sheet cancels the press, which lets go of the mic:
                // Not now still says why.
                if error is AIConsentError { miraNotice = error.localizedDescription }
                guard holdsMic(newRecorder) else { return }
                startingMic = nil
                recorder = nil
                miraNotice = error.localizedDescription
            }
        }
    }

    /// The take ends: the recorder is let go of (the mic is free for the
    /// next take) and the words land in the question for editing, never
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
        miraTakesOut += 1
        let earlier = lastMiraTake
        lastMiraTake = Task {
            let words = await miraWords(from: recorder)
            // Takes land in the order spoken, whichever is written down first.
            await earlier?.value
            miraTakesOut -= 1
            guard let words else { return }
            miraPrompt = miraPrompt.isEmpty ? words : miraPrompt + " " + words
        }
    }

    /// The take's words, or nil with the caption saying why.
    private func miraWords(from recorder: AudioRecording) async -> String? {
        guard let data = try? await recorder.stop(), !data.isEmpty else {
            miraNotice = String(appCopy: "I couldn't catch any words -- try again?")
            return nil
        }
        guard let transcript = await transcribeAcrossATripAway(data) else {
            miraNotice = String(appCopy: "Couldn't reach the transcriber -- try again?")
            return nil
        }
        let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            miraNotice = String(appCopy: "I couldn't catch any words -- try again?")
            return nil
        }
        // An earlier take's notice stays: a new hold clears it as its mic
        // comes up.
        return words
    }

    /// The system ends the take -- the app leaves the foreground (#150),
    /// takes the touch, or interrupts the audio (#218): a live take ends as
    /// if let go, so its words land in the question (or the caption says why
    /// not); a mic still coming up has recorded nothing and is cancelled.
    func stopMiraDictationForBackground() {
        miraPress = nil
        guard miraListening else {
            cancelMiraDictation()
            return
        }
        stopTakeInBackground {
            finishMiraDictation()
            return lastMiraTake
        }
    }

    /// The chat closed mid-take: stop the mic quietly, keep nothing --
    /// also one still coming up, which stops once it is.
    func cancelMiraDictation() {
        miraPress = nil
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
