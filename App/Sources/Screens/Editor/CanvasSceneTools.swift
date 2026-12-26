import Foundation
import MiraNoteKit
import SwiftUI

// MARK: - Text accessory

extension CanvasScene {
    /// Text tool, screen 11: a new block appears on the canvas and the
    /// keyboard rises at once -- typing happens where the words will live.
    /// The block comes on the next main-actor turn, never in the tap's own:
    /// its field must be on screen before it can take focus.
    func armTextMode() {
        let beat = Self.textModeBeat
        if beat > 0 {
            withAnimation(.easeOut(duration: 0.15)) { textModeArming = true }
        } else {
            textModeArming = true
        }
        Task {
            if beat > 0 { try? await Task.sleep(for: .milliseconds(beat)) }
            // Back (or another tool) before it landed called it off.
            guard textModeArming else { return }
            textModeArming = false
            addTextBlock()
        }
    }

    /// No beat by default (#162: the wait read as a stall). Screen-capture
    /// runs and the beat tests stretch one in (`-TEXT_MODE_BEAT <ms>`) to
    /// photograph screen 10, the Text tool lit before the block appears.
    private static var textModeBeat: Int {
        max(0, UserDefaults.standard.integer(forKey: "TEXT_MODE_BEAT"))
    }

    /// The handoff's new block (screens 11-20): Josefin Medium 21, ink
    /// #293322, 230 wide (206 of words inside the 12 pt insets).
    private func addTextBlock() {
        let width = NewTextBlock.width
        let height = TextMeasure.blockHeight(
            text: "", pointSize: TextFace.newBlockSize, fontName: TextFace.newBlockFont, width: width
        )
        // Below what is there; on a near-empty page, a third of the way
        // down the card, clear of the keyboard and the text chrome.
        let position = ElementSpot.text(size: CGSize(width: width, height: height), below: editor.contentBottom)
        let id = editor.addText(
            "", at: position, pointSize: TextFace.newBlockSize,
            size: CGSize(width: width, height: height),
            fontName: TextFace.newBlockFont, colorName: TextFace.newBlockColor
        )
        // addText already recorded the undo point for this compound action.
        editor.startEditingText(id, recordingUndo: false)
        textFocus = id
    }

    /// The block being edited, for showing its current style.
    var editingBlock: TextBlock? {
        guard let id = editor.editingTextItemID,
              case .text(let block) = editor.item(id)?.content else { return nil }
        return block
    }

    /// The accessory above the keyboard (screens 11-20, #205), bottom to
    /// top: the Mira chat box with its mic (T1, T2), the one row of the
    /// text slot, and a caption line when the mic has news. The slot holds
    /// one level at a time: Back and the text row, or a tool's row with its
    /// own Back in the text row's place -- never two stacked. One layer, so
    /// all of it rides up on the keyboard together (#162).
    @ViewBuilder var textAccessory: some View {
        VStack(spacing: 0) {
            textSlot
            WritingChatBox(
                ask: $writingAsk,
                focus: $writingAskFocus,
                dictation: writingDictation(into: .ask),
                recorder: dictating && dictationInto == .ask ? recorder : nil,
                // Not while the block's own take is out: the rewrite would
                // miss its words.
                canGo: !(editingBlock?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    && writingDictation(into: .block) == .idle,
                asking: rewriteAsk != nil,
                hint: selectionCaption == nil ? nil : String(appCopy: "Changes only the selected words."),
                sendNote: writingDictation(into: .block) == .writingDown ? String(appCopy: "Writing it down...") : nil,
                // While the block's take listens, or Done waits for its words,
                // the box's mic waits: a take then would be cleared unsent.
                micHeld: writingDictation(into: .block).isListening || doneWaiting != nil,
                // Why it waits through Done; else the caption, when it is
                // about the box's mic (#292).
                micNote: doneWaiting != nil
                    ? String(appCopy: "Writing it down...")
                    : dictationHintMic == .ask ? dictationHint : nil,
                onGo: askToRewrite,
                onMic: { tapDictation(into: .ask) },
                // The x: the take ends, nothing kept.
                onCancel: cancelDictationIfNeeded,
                onFinish: stopDictation,
                onSystemStop: stopDictationForBackground,
                onEscape: endTextEditing
            )
            // It floats over the page too: the darker rim on a light one.
            .environment(\.overPageRim, overPageRim)
            .padding(.horizontal, Metrics.chromeInset)
            .padding(.top, 8)
        }
        // Over the rows, not among them: the block being written is kept
        // clear of the rows' top, which a caption coming and going with
        // every take would move -- and the page with it.
        .overlay(alignment: .top) {
            if let caption = dictationCaption ?? selectionCaption {
                Text(caption)
                    .font(.miraCaption)
                    .foregroundStyle(Palette.textSecondary)
                    // A kept take's caption -- why, then how to send it
                    // again (#311) -- takes three lines at the largest
                    // text size, or for the rate limit's reason at any,
                    // and one more after Done dropped the box's words;
                    // five leaves one to spare.
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Metrics.chromeInset)
                    .padding(.bottom, 6)
                    // Rises from the rows' top edge, taking no room.
                    .frame(height: 0, alignment: .bottom)
                    .transition(.opacity)
            }
        }
        // 4 above the keyboard.
        .padding(.bottom, 4)
        .animation(.easeOut(duration: 0.15), value: dictationCaption ?? selectionCaption)
        .onAppear { TextOpenTiming.markAccessoryShown() }
    }

    /// A writing mic's take as it shows it: listening from the tap (the
    /// mic may still be coming up), then its words on their way. The other
    /// mic's live take never hides them: the block's words on their way
    /// still hold Send and the chips while the box listens.
    func writingDictation(into: DictationInto) -> ComposerDictation {
        if let since = dictationSince, dictating || startingMic == .text, dictationInto == into {
            return .listening(since: since)
        }
        return writingDown(into: into) ? .writingDown : .idle
    }

    /// The caption over the rows: why nothing landed or a rewrite failed
    /// (the free limit among them, #213). The chat box itself shows the
    /// take. It comes before the selected words' caption (#238).
    private var dictationCaption: String? { dictationHint }

    // MARK: Ending a session

    /// The text row's Back (a page tap, Esc): the session's previews are
    /// kept. Dictated words on their way are waited for (at most
    /// `doneWaitCap`), so they land inside the session -- a take still
    /// listening (the tap toggle) stops and is waited for too.
    func endTextEditing() {
        if dropAskTakes() { boxWordsDropped = true }
        if dictating, editor.editingTextItemID != nil { stopDictation() }
        if writingDown {
            waitForWordsThenEnd()
            return
        }
        finishRewrite()
        if let request = colorRequest {
            editor.commitPreview(of: request.original)
            colorRequest = nil
        }
        textModeArming = false
        editor.endEditingText()
        textFocus = nil
        writingAskFocus = false
        resetTextTools()
    }

    /// Words written in paragraphs (blank lines between them) become one
    /// block per paragraph, stacked under the block (#184): one undo step
    /// gives the single block back.
    func splitWrittenParagraphs(_ id: CanvasItem.ID) {
        editor.splitParagraphs(of: id) { block, width in
            TextMeasure.blockHeight(text: block.text, pointSize: block.pointSize,
                                    fontName: block.fontName, width: width)
        }
    }

    /// The next session opens on the text row (S7).
    func resetTextTools() {
        textRow = nil
        rewrite = nil
        rewriteAsk?.cancel()
        rewriteAsk = nil
        writingAsk = ""
        dictationHint = nil
        writingSnapshot.clear()
        restoredSelection = nil
    }

    /// The header's undo while writing. An open color preview is the newest
    /// change: undo drops it and nothing more. A rewrite preview is
    /// committed first, so undo takes it back like any other step.
    func undoFromHeader() {
        finishRewrite()
        if let request = colorRequest {
            let previewing = previewedColor(request) != nil
            dropColorPreview(request)
            colorRequest = nil
            refocusEditedText()
            if previewing { return }
        }
        editor.undo()
        // The words a kept version of selected words replaced are selected
        // again, and stay the new session's (#238).
        let restored = reselectAfterUndo()
        if textRow == .ai, editor.editingTextItemID != nil { startRewrite(scope: restored) }
    }

    // MARK: AI rewrite in place (screen 15)

    /// A new session on the block, on `scope`'s selected words (#238) or the
    /// whole block.
    func startRewrite(scope: TextSelectionScope? = nil) {
        guard let id = editor.editingTextItemID, let item = editor.item(id),
              case .text(let block) = item.content else { return }
        rewrite = RewriteState(session: TextRewriteSession(original: block.text), original: item, scope: scope)
    }

    /// Leaving the row keeps the version on the canvas, as one undo step.
    func finishRewrite() {
        guard let state = rewrite else { return }
        rewrite = nil
        noteKept(state)
        editor.commitPreview(of: state.original)
    }

    /// A Polish chip: Original, Clean up or Expand. Not while either mic's
    /// take is out (#283), as for Send.
    func pickRewrite(_ choice: TextRewriteSession.Choice) {
        // Not while a take's words are on their way, as Send: a version
        // would miss the block's words, which would land on it afterwards.
        guard writingDictation(into: .block) == .idle,
              writingDictation(into: .ask) == .idle else { return }
        // The words selected now (#238): other words start a new session.
        rescope(to: currentWordSelection())
        guard var state = rewrite, let id = editor.editingTextItemID else { return }
        dictationHint = nil
        if let text = state.session.select(choice) {
            rewrite = state
            showVersion(text, in: id)
            return
        }
        rewrite = state
        guard let mode = choice.mode else { return }
        if state.scope != nil { return fetchSelectedVersion(choice, of: state, in: id) }
        let source = state.session.original
        Task {
            do {
                let result = try await mira.rewriteText(source, mode: mode)
                guard var now = rewrite, now.original.id == id else { return }
                let shown = now.session.resolve(choice, of: source, with: result)
                rewrite = now
                if let shown { showRewrite(shown, in: id) }
            } catch {
                guard var now = rewrite, now.original.id == id else { return }
                now.session.fail(choice, of: source)
                rewrite = now
                showHint(AIConsentError.message(for: error)
                    ?? String(appCopy: "Couldn't rewrite -- try again?"), about: .ask)
            }
        }
    }

    /// The chat box's Send (F6B, H3A): Mira rewrites the block as the words
    /// ask, and the rewrite previews in place on the Polish row with no
    /// chip selected -- Original text reverts, Clean up and Expand still
    /// work -- and the caret goes back to the block. A failure leaves the
    /// words and the caret in the box, to send again.
    private func askToRewrite() {
        let words = writingAsk.trimmingCharacters(in: .whitespacesAndNewlines)
        // Not while a take's words are on their way: the rewrite would miss
        // the block's, or go without the box's.
        guard !words.isEmpty, rewriteAsk == nil, writingDictation(into: .block) == .idle,
              writingDictation(into: .ask) == .idle,
              let id = editor.editingTextItemID else { return }
        // The words selected when the caret moved to the box (#238).
        let selection = currentWordSelection()
        if textRow != .ai { selectTextTool(.ai) }
        rescope(to: selection)
        guard let source = rewrite?.session.original,
              !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let scope = rewrite?.scope
        dictationHint = nil
        // Cancelled when the writing ends: a late answer never lands on
        // the next session's block.
        rewriteAsk = Task {
            do {
                let result = try await requestedRewrite(of: source, scope: scope, asked: words)
                guard !Task.isCancelled else { return }
                rewriteAsk = nil
                guard var now = rewrite, now.original.id == id, now.scope == scope else { return }
                now.requestedWords = result.words
                let shown = now.session.showRequested(result.text, of: source)
                rewrite = now
                if let shown {
                    showVersion(shown, in: id)
                    // Words typed in the box since Send stay.
                    if writingAsk.trimmingCharacters(in: .whitespacesAndNewlines) == words { writingAsk = "" }
                    textFocus = id
                }
            } catch {
                guard !Task.isCancelled else { return }
                rewriteAsk = nil
                guard rewrite?.original.id == id else { return }
                showHint(AIConsentError.message(for: error)
                    ?? String(appCopy: "Couldn't rewrite -- try again?"), about: .ask)
            }
        }
    }

    /// A version on the page: of selected words, with them selected
    /// (#238), or of the whole block.
    private func showVersion(_ text: String, in id: CanvasItem.ID) {
        if rewrite?.scope != nil {
            showSelectedVersion(text, in: id)
        } else {
            showRewrite(text, in: id)
        }
    }

    private func showRewrite(_ text: String, in id: CanvasItem.ID) {
        editor.setText(itemID: id, to: text)
        remeasureEditedText(id)
    }

    /// Typing while the AI row is open makes the typed words the Original.
    func noteTyped(_ text: String?) {
        guard let text else { return }
        // Typing and dictation end the selected words' scope (#238), and
        // a held take (#311).
        noteWordsChanged(text)
        dropHeldTake()
        guard var state = rewrite else { return }
        state.session.adopt(typed: text)
        rewrite = state
    }

    /// A held take ends when the words change under it -- typed in the block
    /// or the box, or another take's landing (#311): its caption goes with
    /// it, so the mic's next tap records anew.
    func dropHeldTake() {
        guard let held = heldTake else { return }
        heldTake = nil
        if dictationHint == held.caption { dictationHint = nil }
    }

    /// Size and face changes re-measure the block so the box fits the type.
    func remeasureEditedText(_ id: CanvasItem.ID) {
        guard let item = editor.item(id), case .text(let block) = item.content else { return }
        editor.autosizeTextHeight(itemID: id, to: TextMeasure.blockHeight(
            text: block.text,
            pointSize: block.pointSize,
            fontName: block.fontName,
            width: item.size.width
        ))
    }
}
