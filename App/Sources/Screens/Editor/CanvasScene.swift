import AVFoundation
import MiraNoteKit
import PhotosUI
import SwiftUI

/// The base editor: the infinite canvas plus the five-tool bar. Background,
/// Voice, Text and Image act directly on the canvas -- Background swaps the
/// tool bar for its one row (#205), Image opens its sheets in place
/// and lifts a photo into its editor (23-29), Voice swaps the bottom bar for
/// a recorder, Text drops an editable block; Sticker leaves for its panel.
/// The composer opens the Mira canvas chat (06); a landed change waits on
/// the result sheet (07); a dragged element floats above the dock over the
/// composer's delete zone (22). Header is Home / undo / Save; Save still
/// files the page and leaves. Writing, Background and the Image tool grey
/// Home and Save (#205); a lifted photo or an edited sticker reads Cancel /
/// Done.
struct CanvasScene: View {
    @Bindable var editor: CanvasViewModel
    @Bindable var mira: MiraCanvasCoordinator
    var imageStudio: ImageStudioService = MockImageStudioService()
    var actions = EditorActions()
    /// A tool requested from another scene (consumed on appear/change).
    @Binding var pendingTool: EditorMode?
    /// A made sticker the Sticker panel's Add sent, landing on arrival.
    @Binding var pendingPlacement: PendingPlacement?
    /// Where the page stands, kept across the Sticker panel's round trip.
    var scrollMemory = CanvasScrollMemory()
    /// The photo editors' state (tile, words, compare, a running edit kept
    /// with Done), one per photo. Held by the flow: the Sticker scene
    /// rebuilds this one, and a kept edit must find its editor after it.
    @Binding var photoEditors: PhotoEditors
    var recorderFactory: @MainActor () -> AudioRecording = { AudioRecorder() }
    var transcription: VoiceTranscriptionService = MockVoiceTranscriptionService()
    /// Where the photo editor's cut-out preview is lifted (#314): on this
    /// phone, or nowhere.
    var cutoutPreviewMatte: ForegroundMatte? = CutoutPreviewMatte.current

    @State var recorderState: RecorderState = .idle
    @State var recorder: AudioRecording?
    @State var recorderNotice: String?
    /// The take Stop just put on the page, while its result sheet shows.
    @State var attachedSound: AttachedSound?
    /// The tool whose row is in the text slot; nil shows the text row.
    @State var textRow: TextTool?
    /// The last tool-slot level change went deeper: its row rises (D7A).
    @State var slotDeeper = true
    @State var rewrite: RewriteState?
    /// The words selected in the block when the caret moved to the chat
    /// box (#238).
    @State var writingSnapshot = WritingSelectionSnapshot()
    /// The words a kept version of selected words replaced, for Undo.
    @State var restoredSelection: RestoredSelection?
    /// The words typed in the chat box while writing (F6B).
    @State var writingAsk = ""
    /// Mira rewriting the block as the chat box asked.
    @State var rewriteAsk: Task<Void, Never>?
    @State var colorRequest: ColorRequest?
    /// The beat between tapping Text and the block appearing (screen 10):
    /// the Text tool shows active and the composer reads as text entry.
    @State var textModeArming = false
    /// Bumped when the keyboard comes and goes outside a writing session,
    /// so the page's hold under a leaving keyboard (`TextKeyboard`) is let go.
    @State private var keyboardMoves = 0
    /// The text tools wait unseen for the keyboard, then ride up on its top
    /// edge as one block (#162: they popped up over the tool bar ~140 ms
    /// before the keyboard came).
    @State private var textToolsShown = false
    /// This open's wait for a keyboard that may never come.
    @State private var textToolsWait: Task<Void, Never>?
    /// When a writing mic (the block's or the chat box's) was tapped: its
    /// clock runs from here.
    @State var dictationSince: Date?
    @State var miraPrompt = ""
    /// The Mira canvas chat (screen 06) is up over the canvas.
    @State var miraChatOpen = false
    /// The Mira chat mic's take is live: its recorder is up and not yet let go
    /// of. Takes let go of and still written down are `miraTakesOut`.
    @State var miraListening = false
    @State var miraTakesOut = 0
    /// The last Mira chat take let go of: the next one lands after it.
    @State var lastMiraTake: Task<Void, Never>?
    /// Why the last Mira chat take brought no words, over the question box.
    @State var miraNotice: String?
    /// A Mira chat take the transcriber turned away with a 429 or 503: the
    /// next tap of the mic sends it again (#311).
    @State var heldMiraTake: HeldMiraTake?
    /// When the Mira chat mic was tapped: its clock runs from here.
    @State var miraSince: Date?
    /// The question's caret (a UTF-16 offset), and where it was when the
    /// mic was tapped: the take's words land there.
    @State var miraCaret: Int?
    @State var miraTakeCaret: Int?
    /// Finished before the mic came up: finish as soon as it is live.
    @State var miraFinishWhenLive = false
    /// The top of the text tools (or color sheet) over the keyboard, global.
    @State private var textToolsTop: CGFloat?
    /// The Background tool's composer words ("Apply to this page").
    @State private var applyWords = ""
    @FocusState var applyFocus: Bool
    /// The keyboard's height while it is up for a Background field, 0 once
    /// it is down: the card keeps its size and the tool rides over it.
    @State private var backgroundKeyboard: CGFloat = 0
    /// Apply's painting is on its way: the composer is Mira's working bar
    /// and the page glows until it lands (R5A).
    @State var applyingBackground = false
    /// Why Apply's painting did not come, shown over the Background row.
    @State var backgroundNotice: String?
    /// The photo editor's AI prompt, lowered by a tap on the photo or page.
    @FocusState private var photoPromptFocus: Bool
    /// The Edit sticker instruction, lowered by a tap on the page.
    @FocusState private var stickerPromptFocus: Bool
    /// A short line over the tool bar (the gesture hint, a dictation that
    /// could not land), gone after a few seconds.
    @State private var gestureHint: String?
    @State private var editingImageItem: CanvasItem.ID?
    /// The photos an Add placed, walked in the photo editor one at a time
    /// (#314); nil for a photo opened on its own.
    @State private var photoSteps: PhotoEditSteps?
    /// The lifted photo's editor, while `editingImageItem` is set.
    private var photoEdit: PhotoEditController? { editingImageItem.flatMap { photoEditors[$0] } }
    /// The Image tool, open in place over the live canvas; nil when closed.
    @State private var imagePhase: ImagePhase?
    @State private var recentPhotos = RecentPhotos()
    @State private var libraryPicks: [LibraryPhoto] = []
    @State private var importingPicks = false
    /// Picks made while another import loads (the system picker during a
    /// grid import): they follow it, never dropped.
    @State private var queuedImports: [QueuedImport] = []
    /// The picks landed with system picker picks still queued behind
    /// them: the photo editor opens on all of them once those have landed.
    @State private var landedPhotos = LandedPhotos()
    /// A Recents photo being carried onto the page (#167), and where the
    /// page card and the Recents sheet stand, to know where it lands.
    @State private var photoDrag = PhotoDragTracker()
    @State private var boardRow: CGRect = .zero
    @State private var recentsFrame: CGRect = .zero
    /// Bumped when a visit or a pick is left; a slower import checks it.
    @State private var importGeneration = 0
    @State private var imageNotice: String?
    /// The Image tool's AI Image words, paintings and their guard.
    @State private var aiImage = AIImageDraft()
    @FocusState private var aiPromptFocused: Bool
    @State private var showsCamera = false
    /// The photo editing session: which photo, how it looked when editing
    /// began, and whether it has been edited since. It outlives the panel
    /// (an AI edit closes it, a caption edit rebuilds it) and ends when
    /// another photo is opened.
    @State private var photoSession: PhotoSession?
    @State private var editingStickerItem: CanvasItem.ID?
    /// The element an edit panel just closed on, scrolled into view.
    @State var revealItem: CanvasItem.ID?
    /// The page before a layout was tried (#183); non-nil while the
    /// template strip is open.
    @State var layoutOriginal: [CanvasItem]?
    @State var layoutPick: PageLayout.Template?
    /// Where the page stood as the strip opened: Cancel and undo go back
    /// there, wherever trying a template scrolled it.
    @State var layoutScroll: CGFloat = 0
    @State var scrollBack: CGFloat?
    @State var backgroundPanelOpen = false
    /// The Background item whose row is in the tool slot; nil shows the
    /// four items.
    @State var backgroundRow: BackgroundRow?
    /// The tool bar or Background's row, just swapped into the dock, waits
    /// hidden before it enters (D7A, `SlotEntrance`).
    @State var slotEntering = false
    /// The Background tool's custom page color sheet, while it is up.
    @State var pageColorEdit: PageColorEdit?
    @State private var showsToolsOnboarding = false
    @State private var dropToDelete: DropToDelete?
    /// The sticker the Sticker panel's Add just placed.
    @State private var landing: Landing?
    @State private var lift = LiftTracker()
    /// The delete zone's top edge (global) while it shows.
    @State private var deleteZoneTop: CGFloat?
    #if DEBUG
    /// -UITEST only: the drop-zone phases one drag went through. XCUITest
    /// cannot look mid-drag, so the trail is left for it to read.
    @State var dropZoneTrail: [String] = []
    #endif
    /// A writing mic's take is live: its recorder is up and not yet let
    /// go of (its words on their way are `writingDown`).
    @State var dictating = false
    /// A strip's mic on its way up; cancelling it stops it once it is.
    @State var startingMic: StartingMic?
    /// The block a dictation's words are for, while they are on their way;
    /// cleared by Cancel and whenever the session ends or moves on.
    @State var dictationTarget: CanvasItem.ID?
    /// The takes for that block still on their way, oldest first; the
    /// newest's task, which the next take's words wait for (spoken order).
    @State var pendingTakes: [UUID] = []
    @State var lastTake: Task<Void, Never>?
    /// A writing take the transcriber turned away with a 429 or 503: the
    /// next tap of its mic sends it again (#311).
    @State var heldTake: HeldTake?
    /// Where the live take's words go: the block, from the mic on its
    /// edge, or the chat box, from the box's own mic.
    @State var dictationInto: DictationInto = .block
    /// The takes on their way that are for the chat box, each with where
    /// the writer was as it was let go of.
    @State var askTakes: [UUID: WriterPlace] = [:]
    /// The newest such take's task, cancelled when the take is dropped (one
    /// at a time: the box's mic waits for its own words).
    @State var askTask: Task<Void, Never>?
    /// The block being written, on the screen: its mic sits on its edge.
    @State var writtenBlockFrame: CGRect?
    /// Times the app left the foreground: a take's request cut off by a
    /// trip away is sent again on return.
    @State var leftForeground = 0
    /// Done is waiting for those words (the wait's token: its cap timer
    /// acts only on its own wait).
    @State var doneWaiting: UUID?
    /// Done dropped the chat box's spoken words: said if the writing then
    /// stays open.
    @State var boxWordsDropped = false
    /// What a page tap or an element tap/drag that ended the writing while
    /// the words were on their way does once the wait is over.
    @State var afterWritingDown: (() -> Void)?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    /// The text rows' caption when the mic is not live: why nothing
    /// landed, or why a rewrite failed.
    @State var dictationHint: String?
    /// The writing mic that caption is about, whose VoiceOver value says
    /// it (#292): set with it by `showHint`.
    @State var dictationHintMic: DictationInto = .ask
    @FocusState var textFocus: CanvasItem.ID?
    /// The caret is in the chat box while writing: still writing (F6B).
    @FocusState var writingAskFocus: Bool
    /// The Mira chat's question has the keyboard (its field is a text view,
    /// not a SwiftUI one: plain state, not a FocusState).
    @State var miraFocus = false

    private let soundStore = SoundFileStore()
    private let imageStore = ImageFileStore()
    private let favoritesStore = StickerFavoritesStore.forCurrentProcess()

    /// Words are being written (or the Text tool is on its way in): the
    /// header greys Home and Save; the text row's Back ends the writing.
    private var writing: Bool { editor.editingTextItemID != nil || textModeArming }

    var body: some View {
        #if DEBUG
        let _ = (RenderCounters.canvasSceneBodies += 1)
        #endif
        Group {
            if showsToolsOnboarding {
                toolsOnboarding
            } else {
                canvas
            }
        }
        .onAppear {
            // The tools introduction meets the first blank page only -- and
            // not when a tool or a placement is already on its way in.
            if editor.items.isEmpty, pendingTool == nil, pendingPlacement == nil,
               HintCenter.shouldShow(ToolsOnboarding.hintID) {
                showsToolsOnboarding = true
            }
            // Before anything is recorded: `hasEdits` compares with the page
            // as the first recorded change finds it, fitted heights and all.
            // Fitted after that, a page only looked at would leave as a
            // draft (#137).
            remeasureTextBlocks()
            // A change made in another scene (a Sticker preset) moved on
            // from a waiting result without this scene seeing it.
            mira.canvasDidChange(editor)
            mira.prepareTurn = { await lookAtUnseenPhotos() }
            mira.renderPage = {
                CanvasSnapshot.jpeg(
                    memory: editor.composedMemory(),
                    canvasWidth: MiraNoteConfig.pageWidth
                )
            }
            // Mira's new words (ios #166) are sized as the canvas sets them.
            mira.measureText = { text, pointSize, fontName, width in
                TextMeasure.blockHeight(text: text, pointSize: pointSize, fontName: fontName, width: width)
            }
            Task { await lookAtUnseenPhotos() }
            consumePendingTool()
            placeArrivingSticker()
            #if DEBUG
            EscapeProbe.listen()
            #endif
        }
    }

    /// Handoff screen 03: Back (to the blank canvas) / undo / Next (on to
    /// Background), the card in the canvas slot, no tool bar -- its 40 pt
    /// stays empty so the card keeps the canvas card's frame -- and the
    /// "Choose your background" bar in the composer's place.
    private var toolsOnboarding: some View {
        EditorScaffold(
            leading: "Back",
            trailing: "Next",
            onLeading: { finishToolsOnboarding(then: nil) },
            onTrailing: { finishToolsOnboarding(then: .background) },
            onUndo: {},
            undoEnabled: false
        ) {
            ToolsOnboarding(onPick: { finishToolsOnboarding(then: $0) })
        } bottom: {
            Color.clear.frame(height: 40)
            ToolsOnboardingBar(onGo: { finishToolsOnboarding(then: .background) })
        }
        // The two-finger scrub is Back, as on any pushed screen.
        .accessibilityAction(.escape) { finishToolsOnboarding(then: nil) }
        .transition(.opacity)
    }

    /// While words are written the page keeps its size and the keyboard
    /// rides over the dock -- and after, until that keyboard is gone (#162:
    /// the page used to shrink above the falling keyboard at once, then
    /// grow back down with it). The Background tool's keyboard rides over
    /// it the same way (final 42).
    private var holdsPageUnderKeyboard: Bool {
        _ = keyboardMoves
        return editor.editingTextItemID != nil || TextKeyboard.up || backgroundPanelOpen || backgroundKeyboard > 0
    }

    /// How far the dock rides up from its place to sit 10 above the
    /// Background keyboard (final 42: the card keeps its size).
    private var backgroundKeyboardLift: CGFloat {
        let inset = Self.homeInset
        return max(0, backgroundKeyboard - inset - Metrics.bottomGap(safeAreaBottom: inset) + 10)
    }

    /// The keyboard rising or falling for a Background field: the dock goes
    /// with it. One rising elsewhere leaves it be.
    private func followBackgroundKeyboard(_ note: Notification) {
        guard backgroundPanelOpen || backgroundKeyboard > 0,
              let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds
        else { return }
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        withAnimation(.easeOut(duration: duration)) { backgroundKeyboard = max(0, screen.maxY - end.minY) }
    }

    /// The home indicator's inset, which the keyboard covers.
    private static var homeInset: CGFloat {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.keyWindow?.safeAreaInsets.bottom ?? 0
    }

    /// Rising: shown the frame the keyboard starts, on its edge. Otherwise
    /// in place.
    private func showTextTools(rising: Bool) {
        guard !textToolsShown else { return }
        if rising {
            textToolsShown = true
        } else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { textToolsShown = true }
        }
        TextOpenTiming.markToolsVisible()
    }

    /// The tools show in place if no keyboard rise is heard within `wait`.
    /// A newer wait replaces this one.
    private func waitForTheKeyboard(_ wait: Duration) {
        textToolsWait?.cancel()
        textToolsWait = Task {
            try? await Task.sleep(for: wait)
            if !Task.isCancelled { showTextTools(rising: false) }
        }
    }

    /// The canvas with the text chrome floating over it.
    private var canvas: some View {
        ZStack(alignment: .bottom) {
            scaffold
                // Writing's start and end move the page as one eased change
                // (it rode on the old writing scrim's fade): without it, the
                // keyboard's inset leaving clamps a page scrolled clear of
                // the tools a frame before it jumps back (#217).
                .animation(.easeOut(duration: 0.2), value: editor.editingTextItemID != nil)
                // While words are written the page keeps its size and the
                // keyboard rides over the dock, as drawn (screens 11-20).
                .ignoresSafeArea(.keyboard, edges: holdsPageUnderKeyboard ? .bottom : [])
                .onReceive(
                    NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
                ) { note in
                    TextKeyboard.up = editor.editingTextItemID != nil
                    if editor.editingTextItemID == nil {
                        keyboardMoves += 1
                    } else if !TextKeyboard.signalMuted {
                        // A hardware keyboard sends a rise of 0 s: nothing
                        // to ride, the tools just show.
                        let rise = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0
                        showTextTools(rising: rise > 0)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { _ in
                    // The field has focus: a software keyboard says it is
                    // rising a few frames later, a hardware one never does
                    // (iOS 26), so the tools wait only a moment more.
                    if editor.editingTextItemID != nil, !textToolsShown, !TextKeyboard.up {
                        waitForTheKeyboard(TextKeyboard.focusWait)
                    }
                    if editor.editingTextItemID != nil { WritingEscape.follow() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { _ in
                    // An input method composing takes Esc back for itself.
                    if editor.editingTextItemID != nil { WritingEscape.follow() }
                }
                // The block's selection as the caret leaves it for the chat
                // box, and its live one again when it comes back (#238).
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification)) {
                    if editor.editingTextItemID != nil { writingSnapshot.fieldEnded($0.object) }
                }
                .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) {
                    writingSnapshot.fieldBegan($0.object)
                }
                .onReceive(NotificationCenter.default.publisher(for: WritingEscape.pressed)) { _ in
                    if editor.editingTextItemID != nil, colorRequest == nil { endTextEditing() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    // After this redraw, which would put the default back.
                    if editor.editingTextItemID != nil { DispatchQueue.main.async { WritingKeyboard.keepDark() } }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                    TextKeyboard.up = false
                    if editor.editingTextItemID == nil { keyboardMoves += 1 }
                }
                .onReceive(
                    NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification),
                    perform: followBackgroundKeyboard
                )
            // The text chrome floats over the page, on the keyboard.
            if editor.editingTextItemID != nil {
                Group {
                    if colorRequest != nil {
                        // 14 above the composer's slot (screens 14 and 20).
                        colorSheet.padding(.bottom, 54 + 14 + 2)
                    } else {
                        textAccessory
                    }
                }
                // The board keeps the block being written above these.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { textToolsTop = $0 }
                // Unseen, they wait on the screen's bottom edge, where the
                // keyboard's top starts; shown, they go up with the
                // keyboard's own move (a little ahead of its edge at first,
                // as before: the home inset closes as it rises).
                .padding(.bottom, textToolsShown ? 0 : -Self.homeInset)
                .animation(nil) { $0.opacity(textToolsShown ? 1 : 0) }
                .allowsHitTesting(textToolsShown)
            }
            // The block's own mic, on its edge; its take under the block.
            if editor.editingTextItemID != nil, colorRequest == nil, textToolsShown,
               let block = writtenBlockFrame {
                GeometryReader { screen in
                    blockMic(on: block, in: screen.frame(in: .global), above: textToolsTop)
                }
            }
            if pageColorEdit != nil {
                // A tap anywhere outside the sheet cancels it.
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture { closePageColorSheet(keeping: false) }
                pageColorSheet.padding(.bottom, 54 + 14 + 2)
            }
        }
        .overlay { PhotoDragGhost(tracker: photoDrag, pagePoint: pagePoint) }
        .onChange(of: imagePhase) { _, phase in
            // Recents closed mid-carry: its cell, and the gesture, are gone.
            if phase != .library { photoDrag.drag = nil }
        }
        .onChange(of: backgroundPanelOpen) { _, open in
            if !open {
                backgroundRow = nil
                closePageColorSheet(keeping: false)
                // Closed mid-painting: the turn runs on in the Mira strip.
                applyingBackground = false
                backgroundNotice = nil
            }
            // Opening Background moves on from a waiting result (Keep):
            // its sheet would draw over the tool's rows.
            if open, receipt != nil { mira.dismiss() }
        }
    }

    /// The canvas scene proper: header, page, dock, and the scene's
    /// lifecycle (the canvas adds the floating text chrome).
    private var scaffold: some View {
        let header = self.header
        return EditorScaffold(
            leading: header.leading,
            trailing: header.trailing,
            onLeading: header.onLeading,
            onTrailing: header.onTrailing,
            onUndo: headerUndo,
            undoEnabled: headerUndoEnabled,
            leadingEnabled: header.leadingEnabled,
            trailingEnabled: header.trailingEnabled,
            // Screen 07: Save turns forest while a Mira change waits.
            trailingFill: receipt == nil || writing ? Palette.action : Palette.forest,
            pageInert: editingImageItem != nil,
            onPageTap: photoPageTapped
        ) {
            board
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { boardRow = $0 }
                // Mira is painting: a soft glow breathes on the page (R5A).
                .overlay {
                    if applyingBackground {
                        PaintingGlow(reduceMotion: ReduceMotion.resolved(reduceMotion))
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: applyingBackground)
                .overlay(alignment: .bottom) {
                    if let receipt, layoutOriginal == nil {
                        // Screen 07: what Mira changed and what she kept.
                        ResultSheet(
                            title: receipt.changed,
                            detail: receipt.kept,
                            titleID: "mira.receipt",
                            detailID: "mira.kept",
                            canRevert: mira.receiptCanRevert,
                            revertID: "mira.revert",
                            keepID: "mira.keep",
                            onRevert: { mira.revert(editor: editor) },
                            onKeep: { mira.dismiss() }
                        )
                        // Inside the card, as every sheet over it.
                        .padding(.horizontal, Metrics.chromeInset)
                        .padding(.bottom, Metrics.sheetInCard)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: receipt)
                .overlay {
                    // With the color sheet up, a tap on the page cancels it
                    // instead of ending the writing.
                    if colorRequest != nil {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { closeColorSheet(keeping: false) }
                    }
                }
        } sheet: {
            toolSheet
        } bottom: {
            // One container: the zone sits on its last 54 pt -- the
            // composer's slot on the idle canvas (screen 22).
            VStack(spacing: 16) { bottomCluster }
                .overlay(alignment: .bottom) {
                    if dropToDelete != nil {
                        DeleteDropZone()
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
                                deleteZoneTop = $0
                            }
                            .transition(.opacity)
                    }
                }
                // Screen 09: the result sheet floats inside the canvas
                // card's foot, as every sheet over it.
                .overlay(alignment: .top) {
                    if attachedSound != nil, dropToDelete == nil {
                        soundAttachedSheet
                            .padding(.horizontal, Metrics.chromeInset)
                            .offset(y: -(ResultSheet.height + Metrics.canvasToToolBar + Metrics.sheetInCard))
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: dropToDelete)
                .animation(.easeOut(duration: 0.2), value: attachedSound)
                .offset(y: -backgroundKeyboardLift)
        }
        .overlay {
            if dropToDelete != nil {
                LiftedLayerHost(
                    tracker: lift,
                    armed: dropToDelete == .armed,
                    zoneTop: deleteZoneTop,
                    textFocus: $textFocus
                )
                .environment(\.overPageRim, overPageRim)
            }
        }
        .overlay {
            if miraChatOpen {
                miraChat
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: miraChatOpen)
        #if DEBUG
        .background(dropZoneTrailProbe)
        .background(DebugStateProbe { debugState })
        #endif
        .onDisappear {
            cancelRecording()
            // No mic left on behind a closed editor, and no Text beat
            // opening a session in a scene nobody sees.
            cancelDictationIfNeeded()
            cancelMiraDictation()
            textModeArming = false
            WritingEscape.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            // The mic stops when the app leaves the foreground, the take
            // kept as if finished. A Voice recording stops as if Stop were
            // pressed: what it captured goes on the page.
            if phase != .active {
                leftForeground += 1
                stopDictationForBackground()
                stopMiraDictationForBackground()
                stopRecording()
                holdDoneCap(inBackground: phase == .background)
            } else {
                restartDoneCap()
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: RunLoop.main)
        ) { note in
            // A call, Siri or an alarm takes the audio: the recorder stops
            // capturing, so a live take ends as if finished (#218), and a
            // Voice recording as if Stop were pressed. The mic stays off
            // when the interruption ends. (iOS 16 and later never send the
            // old `appWasSuspended` reason, so none is filtered.)
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
            stopDictationForBackground()
            stopMiraDictationForBackground()
            stopRecording()
        }
        #if DEBUG
        .onChange(of: dictating || miraListening || voiceRecording) { _, live in
            if live { interruptAudioIfAsked() }
        }
        #endif
        .onChange(of: pendingTool) { consumePendingTool() }
        .onChange(of: editor.selectedItemID) { _, selected in
            // Layer-1 onboarding: the gesture hint appears on the first
            // selection ever, then graduates for good.
            guard selected != nil, HintCenter.shouldShow("gesture-basics") else { return }
            HintCenter.graduate("gesture-basics")
            flashHint(String(appCopy: "Drag to move. Two fingers tilt. Long-press for more."))
        }
        .onChange(of: editor.changeCount) {
            // A user edit while a receipt shows makes Revert dishonest: the
            // receipt steps aside. Here, not in MiraCard, which a panel or the
            // recorder can unmount -- the receipt then came back stale.
            mira.canvasDidChange(editor)
            // Same for the attached take: Revert would undo something else.
            if let attachedSound, attachedSound.changeCount != editor.changeCount {
                self.attachedSound = nil
            }
            // The edited photo can be deleted or undone away by canvas
            // interactions above the panel; close the panel when its item
            // is no longer an image.
            if let id = editingImageItem {
                if case .image = editor.item(id)?.content {} else {
                    photoSteps = nil
                    editingImageItem = nil
                }
            }
            photoEditors.dropDeleted(on: editor)
            if let id = editingStickerItem {
                if case .sticker = editor.item(id)?.content {} else {
                    editingStickerItem = nil
                }
            }
            // Committed changes that rewrite text from OUTSIDE typing --
            // Mira transforms, undo -- must also re-fit their blocks, or a
            // longer polish truncates. No-op for untouched blocks.
            remeasureTextBlocks()
        }
        .onChange(of: editor.editingTextItemID) { ended, editing in
            // Each open waits for its own keyboard: an earlier wait never
            // shows a later open's tools.
            textToolsWait?.cancel()
            textToolsWait = nil
            if editing == nil {
                textToolsShown = false
            } else if !textToolsShown {
                // A keyboard already up brings no new rise.
                if TextKeyboard.up {
                    showTextTools(rising: false)
                } else {
                    // Never left without tools if no keyboard comes.
                    waitForTheKeyboard(TextKeyboard.toolsWait)
                }
            }
            // Writing that ended splits on its blank lines, one block per
            // paragraph (#184) -- after its open previews are kept, like
            // Back keeps them, each its own step.
            if let ended, ended != editing {
                finishRewrite()
                // The next block, even one opened straight from this one
                // ("Edit text"), starts on the text row (S7).
                textRow = nil
                if let request = colorRequest {
                    editor.commitPreview(of: request.original)
                    colorRequest = nil
                }
                splitWrittenParagraphs(ended)
                // A block opened straight from this one ("Edit text") is a
                // new session: the chat box's words and a Go still running
                // were this block's, and the next starts on its own rows.
                if editing != nil { resetTextTools() }
            }
            // The chat box goes with the session: its takes are dropped
            // quietly.
            dropAskTakes()
            // Words on their way belong to the session that asked for them:
            // never landed after it ends or moves on -- the page says so.
            if dictationTarget != nil {
                if editing == nil {
                    flashHint(String(appCopy: "Couldn't catch those words."))
                } else {
                    showHint(String(appCopy: "Couldn't catch those words."), about: .block)
                }
            }
            dictationTarget = nil
            // Takes chain only within a session: a slow take of the one
            // that ended never holds back the next session's.
            pendingTakes = []
            askTakes = [:]
            lastTake = nil
            doneWaiting = nil
            boxWordsDropped = false
            afterWritingDown = nil
            if editing == nil {
                WritingEscape.stop()
                resetTextTools()
                cleanUpEmptyText()
                cancelDictationIfNeeded()
            } else {
                // Writing takes the bottom cluster; the Background row must
                // not come back over Mira's strip once it ends.
                backgroundPanelOpen = false
            }
        }
        .onChange(of: editingImageItem) { left, now in
            // The panel let go of a photo: its session picks up from here,
            // unless something else changes the photo first (#102).
            if let left { notePhotoSeen(left) }
            // An edit kept with Done runs on: its controller waits for the
            // photo to be opened again.
            if let left, left != now { photoEditors.close(left) }
        }
        .sheet(isPresented: $showsCamera) {
            CameraSheet { data in
                guard let data, let id = placer.place(data, name: "Camera photo") else {
                    imageNotice = String(appCopy: "That photo couldn't be saved. Try again?")
                    return
                }
                closeImageTool(selecting: [id])
                editPlaced([id])
            }
        }
        .onChange(of: dropToDelete) { _, phase in
            // Moving an element lowers any keyboard -- canvas text already
            // ends editing; the composers must too, or a drop over the
            // keyboard would delete with no sign over it.
            if phase != nil {
                miraFocus = false
                applyFocus = false
            }
            #if DEBUG
            dropZoneTrail.append(phase.map { $0 == .armed ? "armed" : "dragging" } ?? "none")
            #endif
        }
        .onChange(of: mira.isWorking) { _, working in
            // A running turn owns the strip (Stop, then the receipt) --
            // except the Background tool's own Apply, which shows its work
            // in the tool's composer; the tool stays once the painting lands.
            if working {
                if !applyingBackground { backgroundPanelOpen = false }
            } else if applyingBackground {
                finishBackgroundApply()
            }
        }
        .onChange(of: applyFocus) { _, focused in
            // Typing a new painting moves on from the last one's receipt,
            // which the keyboard would cover (F4A).
            if focused { keepPaintReceipt() }
        }
        .onChange(of: textFocus) { left, focus in
            // Interactive keyboard dismissal clears focus without going
            // through the Done button; keep the editing state in sync. The
            // color sheet lowers the keyboard on purpose and keeps writing,
            // and the caret moving to the chat box is still writing (F6B).
            guard focus == nil, !writingAskFocus, let writing = editor.editingTextItemID, colorRequest == nil
            else { return }
            if let left, left != writing {
                // "Edit text" on another block: the caret left the block the
                // writing moved on from, and goes on to the one now written,
                // as from the chat box (#236: the writing used to end).
                textFocus = writing
            } else {
                endTextEditing()
            }
        }
        .onChange(of: writingAskFocus) { _, focus in
            // The caret leaving the chat box for nowhere -- the box giving
            // way to the live mic's waveform -- goes back to the block, which
            // the words land in: still writing. Back and a page tap end it
            // themselves.
            if !focus, textFocus == nil, let id = editor.editingTextItemID, colorRequest == nil,
               doneWaiting == nil {
                textFocus = id
            }
        }
        .onChange(of: editingBlock?.text) { _, text in noteTyped(text) }
        .onChange(of: writingAsk) { dropHeldTake() }
        .onChange(of: miraPrompt) { dropHeldMiraTake() }
    }

    private var board: some View {
        CanvasBoardView(
            editor: editor,
            soundStore: soundStore,
            textFocus: $textFocus,
            workingItemIDs: mira.workingItemIDs,
            // Trying layouts: the page is a preview, Cancel and Done decide.
            locked: layoutOriginal != nil,
            hidesSelectionChrome: editingImageItem != nil,
            onEditImage: editOnePhoto,
            onEditSticker: { id in
                guard !mira.isWorking, !refusedForAIImage() else { return }
                cancelRecording()
                cancelDictationIfNeeded()
                backgroundPanelOpen = false
                editingStickerItem = id
            },
            onPaperTap: {
                // An armed recorder holds nothing yet, so a paper tap
                // folds it like it folds the text tools. Recording keeps
                // its bar: a stray tap must not lose audio.
                if case .armed = recorderState { recorderState = .idle }
                // Background folds back to the tool bar -- once Apply's
                // keyboard is down: the first tap only lowers it -- and the
                // Image tool folds before anything is picked.
                if applyFocus {
                    applyFocus = false
                } else if backgroundPanelOpen {
                    closeBackground()
                }
                if imagePhase == .choose { endImageVisit() }
                // Edit sticker and AI Image stay open; the tap only lowers
                // their keyboards.
                stickerPromptFocus = false
                aiPromptFocused = false
            },
            onFavorite: { item in
                switch item.content {
                case .sticker(let sticker):
                    favoritesStore.add(sticker)
                case .image(let ref):
                    favoritesStore.add(GeneratedSticker(
                        prompt: ref.displayName,
                        symbolName: "photo",
                        fileName: ref.fileName,
                        kind: .image
                    ))
                case .text, .sound:
                    break
                }
            },
            // Ending the writing then waits for the words, as Done does.
            onEndWritingThen: writingDown(into: .block) || (dictating && dictationInto == .block) ? { then in
                afterWritingDown = then
                endTextEditing()
            } : nil,
            onWrittenFrame: { writtenBlockFrame = $0 },
            revealItem: $revealItem,
            revealWords: mira.landedWords,
            revealCover: receipt == nil ? 0 : ResultSheet.height + Metrics.sheetInCard,
            scrollBack: $scrollBack,
            dropToDelete: $dropToDelete,
            lift: lift,
            pendingSoundMarker: pendingSoundMarker,
            textToolsTop: editor.editingTextItemID == nil ? nil : textToolsTop,
            landing: landing,
            scrollMemory: scrollMemory
        )
        // The voice marker's "tap to play" pill floats on the page too.
        .environment(\.overPageRim, overPageRim)
    }

    /// The sticker the panel's Add sent, landing where its hop ended:
    /// one undo step, selected so it moves at once, announced with Undo.
    private func placeArrivingSticker() {
        guard let pending = pendingPlacement else { return }
        pendingPlacement = nil
        let id = editor.addSticker(
            GeneratedSticker(prompt: pending.prompt, symbolName: "sparkles", fileName: pending.fileName),
            at: pending.at
        )
        editor.select(id)
        landing = Landing(itemID: id)
    }

    // MARK: Bottom cluster (instrument panel + context bar)

    @ViewBuilder private var bottomCluster: some View {
        // While words are being written the accordion takes the bottom
        // slot: above the software keyboard when there is one, at the
        // screen bottom with a hardware keyboard -- visible either way
        // (it used to ride the keyboard toolbar, which a connected
        // hardware keyboard simply never shows).
        if editor.editingTextItemID != nil {
            // The dock keeps its room, so the page keeps its size; the
            // keyboard and the text chrome ride over it (CanvasScene.body).
            Color.clear.frame(height: 40)
            if colorRequest != nil {
                // Screens 14 and 20: the keyboard is down and the composer
                // is back under the sheet; a tap there is a tap outside it.
                MiraBar(
                    coordinator: mira,
                    editor: editor,
                    prompt: $miraPrompt,
                    placeholder: "Ask Mira to refine...",
                    goNote: miraGoNote,
                    onTap: {}
                )
                .allowsHitTesting(false)
                .contentShape(Rectangle())
                .onTapGesture { closeColorSheet(keeping: false) }
            } else {
                Color.clear.frame(height: 54)
            }
        } else if textModeArming {
            toolBar(active: .text)
            MiraBar(
                coordinator: mira,
                editor: editor,
                prompt: $miraPrompt,
                placeholder: "Ask Mira to refine...",
                goNote: miraGoNote,
                onTap: openMiraChat
            )
        } else {
            if let gestureHint {
                Text(gestureHint)
                    .font(.miraCaption)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, Metrics.chromeInset)
                    .transition(.opacity)
            }
            if editingImageItem != nil, let photoEdit {
                toolBar(active: .image)
                PhotoEditComposer(controller: photoEdit, focus: $photoPromptFocus)
            } else if let imagePhase {
                toolBar(active: .image)
                imageComposer(imagePhase)
            } else if let editingStickerItem {
                StickerEditPanel(
                    editor: editor,
                    itemID: editingStickerItem,
                    studio: imageStudio,
                    focus: $stickerPromptFocus,
                    onClose: {
                        revealItem = editingStickerItem
                        self.editingStickerItem = nil
                    },
                    onSelectTool: handleTool
                )
            } else if backgroundPanelOpen {
                // The tool's row in the tool bar's place; the composer below
                // asks Mira to paint a backdrop from words (screen 05).
                backgroundSlot
                    .modifier(SlotEntrance(deeper: true, waiting: slotEntering))
                BackgroundApplyBar(
                    words: $applyWords,
                    focus: $applyFocus,
                    painting: applyingBackground,
                    onApply: applyBackground,
                    onStop: { mira.stop() }
                )
            } else if layoutOriginal != nil {
                toolBar(active: .layout)
                layoutStrip
            } else {
                recorderCluster
            }
        }
    }

    @ViewBuilder private var recorderCluster: some View {
        switch recorderState {
        case .idle:
            if let recorderNotice {
                Text(recorderNotice)
                    .font(.miraCaption)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, Metrics.chromeInset)
            }
            // Voice stays lit while its take's result sheet shows (09).
            toolBar(active: attachedSound == nil ? nil : .voice)
                .modifier(SlotEntrance(deeper: false, waiting: slotEntering))
            // The card and the bar are one conversational dock.
            VStack(spacing: 6) {
                MiraCard(
                    coordinator: mira,
                    editor: editor,
                    onRephrase: openMiraChat,
                    onRetry: {
                        miraPrompt = ""
                        mira.retry(editor: editor)
                    }
                )
                MiraBar(
                    coordinator: mira,
                    editor: editor,
                    prompt: $miraPrompt,
                    placeholder: composerPlaceholder,
                    refinesInPlace: blockToRefineInPlace != nil,
                    goNote: miraGoNote,
                    onTap: tapComposer
                )
            }
        case .armed:
            toolBar(active: .voice)
            armedBar
        case .recording(let start):
            toolBar(active: .voice)
            if let recorder {
                recordingBar(since: start, recorder: recorder)
            }
        }
    }

    /// The composer's context copy: beside a new take (screen 09), with an
    /// element selected (21) or while a Mira result waits (07).
    private var composerPlaceholder: String {
        if attachedSound != nil { return "Ask Mira to adjust sound..." }
        return receipt == nil && editor.selectedItemID == nil ? "Ask Mira anything" : "Ask Mira to refine..."
    }

    /// While a take records, where it will land (screen 08).
    private var pendingSoundMarker: CGPoint? {
        guard case .recording = recorderState else { return nil }
        // The marker's ring sits at the leading edge of addSound's 200 pt box.
        let landing = soundLanding
        return CGPoint(x: landing.x - 100 + CanvasElementView.soundRing / 2, y: landing.y)
    }

    /// Where Stop puts a take: on a blank page where screen 09 draws its
    /// marker, otherwise just below the lowest element.
    private var soundLanding: CGPoint {
        ElementSpot.sound(below: editor.contentBottom)
    }

    /// An AI image on its way or waiting to be picked took seconds and real
    /// credits: no tool tap or element editor drops or hides it, only Cancel
    /// (as stickers). True after saying so in its sheet.
    private func refusedForAIImage() -> Bool {
        guard imagePhase == .generate, aiImage.holdsWork else { return false }
        aiImage.notice = Self.aiImageWaiting
        return true
    }

    private func handleTool(_ mode: EditorMode) {
        guard !refusedForAIImage() else { return }
        // Trying layouts: Layout again, or any other tool, ends it as Cancel.
        if layoutOriginal != nil {
            cancelLayout()
            if mode == .layout { return }
        }
        // Any tool tap closes the edit panels first -- one owner of
        // the bottom cluster at a time. Background toggles its own panel.
        // The photos of an Add not yet visited stay as placed.
        photoSteps = nil
        editingImageItem = nil
        editingStickerItem = nil
        // Another tool during the Text beat calls the new block off.
        if mode != .text { textModeArming = false }
        // Moving on keeps an attached take (its sheet's Keep).
        attachedSound = nil
        let backgroundWasOpen = backgroundPanelOpen
        backgroundPanelOpen = false
        // The Image tool toggles shut only from its first sheet.
        let imageWasOpen = imagePhase
        if mode != .image { endImageVisit() }
        switch mode {
        case .background:
            // Same guards as the recorder: the panel would unmount a live
            // Mira turn's Stop, and a take being recorded is not thrown
            // away by the tool beside Voice (an armed one folds).
            guard !mira.isWorking else { return }
            if case .recording = recorderState { return }
            cancelRecording()
            if !backgroundWasOpen { enterSlot() }
            backgroundPanelOpen = !backgroundWasOpen
        case .text:
            guard !textModeArming else { return }
            TextOpenTiming.begin()
            armTextMode()
        case .voice:
            // The tool arms the recorder; only the Record button goes live.
            // One audio owner at a time: not while dictating, and recording
            // would unmount the Mira strip mid-turn.
            switch recorderState {
            case .idle where !dictating && !mira.isWorking:
                recorderState = .armed
            case .armed:
                recorderState = .idle
            default:
                break
            }
        case .image:
            cancelRecording()
            switch imageWasOpen {
            case nil: openImageTool()
            case .choose: endImageVisit()
            // Picking: the tap brings back the first sheet, and leaves a
            // pick still importing (it must not land afterwards).
            case .library:
                cancelImport()
                imagePhase = .choose
            case .generate: imagePhase = .choose
            }
        case .sticker:
            cancelRecording()
            actions.selectMode(.sticker)
        case .layout:
            if let layoutBlocked {
                flashHint(layoutBlocked)
                return
            }
            cancelRecording()
            openLayout()
        }
    }

    /// The tool bar with the canvas's Layout state: dimmed, a tap says why.
    private func toolBar(active: EditorMode?) -> InputModeBar {
        InputModeBar(active: active, layoutEnabled: canLayout, layoutHint: layoutBlocked,
                     onDimmedLayout: { if let layoutBlocked { flashHint(layoutBlocked) } }, onSelect: handleTool)
    }

    /// Edit sticker's Cancel and Done: an edit replaces the sticker and
    /// closes the panel as it lands, so there is nothing to keep or take
    /// back here (a running one's result is ignored when it lands).
    private func closeStickerEditor() {
        guard let id = editingStickerItem else { return }
        revealItem = id
        editingStickerItem = nil
    }

    /// The Background tool's Apply (owner, TestFlight 1.0(6)). With no words
    /// the rows' choices are already on the page: back to the canvas.
    /// With words Mira paints a backdrop; the row stays while she works.
    private func applyBackground(_ words: String) {
        guard !words.isEmpty else {
            closeBackground()
            return
        }
        guard !mira.isWorking else { return }
        backgroundNotice = nil
        applyingBackground = true
        mira.askBackground(words, editor: editor)
    }

    /// Apply's turn ended: landed, its receipt floats on the card's foot
    /// and the row stays (F4A); failed, the row's caption says why (once --
    /// not again in the strip) with the words back; stopped, the words back.
    private func finishBackgroundApply() {
        applyingBackground = false
        // Only a stop or a failure gives the words back.
        applyWords = mira.refillPrompt ?? applyWords
        mira.refillPrompt = nil
        switch mira.phase {
        case .failure(let failure):
            backgroundNotice = failure.message
            mira.dismiss()
        case .idle, .receipt:
            // Stopped, or landed: the receipt floats over the row (F4A).
            break
        default:
            // Anything else waits in the Mira strip, which the tool covers.
            closeBackground()
        }
    }

    // MARK: Header

    private struct Header {
        let leading: String
        let trailing: String
        let onLeading: () -> Void
        let onTrailing: () -> Void
        var leadingEnabled = true
        var trailingEnabled = true
    }

    /// The labels per state (#205 spec 1): a lifted photo or an edited
    /// sticker Cancel / Done (E4B, F3A), trying layouts Cancel / Done; the
    /// bare canvas Home / Save, greyed while writing, Background or the
    /// Image tool is open (R2B, F1A) -- the tool closes first.
    private var header: Header {
        if layoutOriginal != nil {
            return Header(leading: "Cancel", trailing: "Done", onLeading: cancelLayout, onTrailing: keepLayout)
        }
        if editingImageItem != nil {
            return Header(leading: "Cancel", trailing: "Done",
                          onLeading: cancelPhotoEdit, onTrailing: closePhotoEditor)
        }
        if editingStickerItem != nil {
            return Header(leading: "Cancel", trailing: "Done",
                          onLeading: closeStickerEditor, onTrailing: closeStickerEditor)
        }
        // AI paintings waiting to be picked: as a made sticker waits (H2),
        // the leading pill is Cancel and lets them go.
        if imagePhase == .generate, aiImage.holdsWork {
            return Header(leading: "Cancel", trailing: "Save", onLeading: {
                aiImage.discard()
                imagePhase = .choose
            }, onTrailing: actions.done, trailingEnabled: false)
        }
        let greyed = writing || backgroundPanelOpen || imagePhase != nil
        return Header(leading: "Home", trailing: "Save", onLeading: actions.leading, onTrailing: actions.done,
                      leadingEnabled: !greyed, trailingEnabled: !greyed)
    }

    /// The header's undo: while a photo is lifted, only that visit's own
    /// steps, like the floating Undo -- never a change on the inert page. The
    /// sticker panel's visit records no step while it is open (its edit
    /// lands as it closes), so there it has none to take back.
    private var headerUndo: () -> Void {
        // Trying layouts: undo goes back to the page before any of them.
        if layoutOriginal != nil { return undoLayoutTry }
        if writing { return undoFromHeader }
        if editingImageItem != nil { return { photoEdit?.undo() } }
        if editingStickerItem != nil { return {} }
        return editor.undo
    }

    private var headerUndoEnabled: Bool {
        if let layoutOriginal { return !PageLayout.sameArrangement(editor.memory.items, layoutOriginal) }
        if writing { return editor.canUndo }
        if editingImageItem != nil { return photoEdit?.canUndo == true }
        return editingStickerItem == nil && editor.canUndo
    }

    // MARK: Image tool (handoff screens 23-26)

    private var placer: PhotoPlacer { PhotoPlacer(editor: editor, studio: imageStudio) }

    private func openImageTool() {
        imageNotice = nil
        libraryPicks = []
        cancelImport()
        imagePhase = .choose
    }

    /// Closes the Image tool (another tool, a tap on the page). Never with
    /// an AI image waiting: those paths are guarded first.
    private func endImageVisit() {
        imagePhase = nil
        libraryPicks = []
        imageNotice = nil
        aiImage.discard()
        cancelImport()
    }

    /// Photos landed (Add, Camera, an AI painting): the tool closes and the
    /// page shows them, the last one selected (F10A). A block opened while
    /// they imported keeps its writing: selecting would end it.
    private func closeImageTool(selecting ids: [CanvasItem.ID]) {
        endImageVisit()
        guard editor.editingTextItemID == nil else { return }
        editor.select(ids.last)
    }

    /// An import landed: with system picker picks queued behind it the tool
    /// stays open (Home and Save greyed) until the last one lands (#236).
    /// Then every photo they placed opens in the photo editor, one at a
    /// time in the order they landed (#314).
    private func importLanded(_ ids: [CanvasItem.ID]) {
        guard let steps = landedPhotos.landed(ids, moreQueued: !queuedImports.isEmpty) else { return }
        closeImageTool(selecting: ids)
        editPlaced(steps.photos)
    }

    static var aiImageWaiting: String { String(appCopy: "Pick an image first, or Cancel to let it go.") }

    /// A candidate tapped: it lands like a library photo (aspect-true, one
    /// undo step, looked at by vision) and the tool closes on it (G9).
    private func placeAIImage(_ index: Int) {
        var placed: CanvasItem.ID?
        aiImage.pick(index) { data, prompt in
            placed = placer.place(data, name: prompt)
            return placed != nil
        }
        if let placed { closeImageTool(selecting: [placed]) }
    }

    /// A slow import (iCloud originals) still loading belongs to a visit,
    /// or a pick, the user has left: it must not land afterwards.
    private func cancelImport() {
        importGeneration += 1
        importingPicks = false
        queuedImports = []
        landedPhotos.reset()
    }

    @ViewBuilder private var toolSheet: some View {
        if editingImageItem != nil, let photoEdit, let session = photoSession,
           session.itemID == photoEdit.itemID {
            PhotoEditOverlay(
                controller: photoEdit,
                original: session.original,
                edited: session.edited,
                steps: photoSteps,
                onSkip: skipEditing
            )
            // A tap on the photo lowers the AI prompt's keyboard (the sheet
            // sits under it while it is up).
            .onTapGesture { photoPromptFocus = false }
        } else if editor.editingTextItemID == nil {
            switch imagePhase {
            case .choose:
                ChoosePhotosSheet(
                    notice: imageNotice,
                    onLibrary: { imagePhase = .library },
                    onCamera: {
                        if CameraSheet.isAvailable {
                            showsCamera = true
                        } else {
                            imageNotice = String(appCopy: "The camera isn't available here.")
                        }
                    },
                    onGenerate: {
                        aiImage.notice = nil
                        imagePhase = .generate
                    },
                    onSamples: placeSamples
                )
                .transition(.opacity)
            case .generate:
                AIImageSheet(draft: aiImage, onPick: placeAIImage)
                    // A tap on the sheet lowers the prompt's keyboard (#120).
                    .onTapGesture { aiPromptFocused = false }
                    .transition(.opacity)
            case .library:
                RecentsSheet(
                    library: recentPhotos,
                    selection: $libraryPicks,
                    onSystemPicks: { load in importPicks(load: load, then: importLanded) },
                    onDrag: { photoDrag.drag = $0 },
                    onDrop: dropPhoto
                )
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recentsFrame = $0 }
                .transition(.opacity)
            case nil:
                EmptyView()
            }
        }
    }

    @ViewBuilder private func imageComposer(_ phase: ImagePhase) -> some View {
        switch phase {
        case .choose:
            ToolComposer(
                placeholder: "Open Photo Library",
                action: "Go",
                fieldID: "image.composer",
                actionID: "image.composer.go",
                onAction: { imagePhase = .library }
            )
        case .generate:
            ToolComposer(
                placeholder: "Describe an image",
                text: Binding(get: { aiImage.prompt }, set: { aiImage.prompt = $0 }),
                action: "Generate",
                actionWidth: 74,
                actionEnabled: aiImage.canGenerate,
                fieldID: "image.prompt",
                actionID: "image.generate.run",
                focus: $aiPromptFocused,
                onAction: {
                    aiPromptFocused = false
                    aiImage.generate(with: imageStudio)
                }
            )
        case .library:
            // The only Add (E3A): the picks importing are its, so a second
            // tap waits them out.
            ToolComposer(
                placeholder: "Add selected photos to canvas",
                action: "Add",
                actionEnabled: !libraryPicks.isEmpty && !importingPicks,
                fieldID: "image.composer",
                actionID: "image.composer.add",
                onAction: addPicks
            )
        }
    }

    /// The grid's picks are imported once: while they load, Add waits
    /// (only the system picker's picks queue behind them). They land, the
    /// tool closes on them (F10A), and they open in the photo editor (#314).
    private func addPicks() {
        guard !libraryPicks.isEmpty, !importingPicks else { return }
        importPicks(load: libraryLoad, then: importLanded)
    }

    /// A Recents photo let go over the page lands right there, the Recents
    /// sheet staying open for the next one; let go anywhere else, nothing.
    /// Its own import: the grid's other picks stay picked.
    private func dropPhoto(_ drag: PhotoDrag) {
        guard let spot = pagePoint(drag.point), !importingPicks else { return }
        let generation = importGeneration
        let library = recentPhotos
        Task {
            let data = await library.data(for: [drag.photo]).first
            guard generation == importGeneration, imagePhase == .library else { return }
            guard let data, placer.place(data, name: "Library photo", at: spot) != nil else {
                imageNotice = String(appCopy: "Those photos couldn't be imported. Try different ones?")
                return
            }
        }
    }

    /// A global point over the page card's visible part (not under the
    /// Recents sheet), in page points; nil anywhere else.
    private func pagePoint(_ point: CGPoint) -> CGPoint? {
        let card = boardRow.insetBy(dx: Metrics.canvasInset, dy: 0)
        guard card.contains(point), !recentsFrame.contains(point) else { return nil }
        let scale = CanvasCard.pageScale(rowWidth: boardRow.width)
        return CGPoint(x: (point.x - card.minX) / scale,
                       y: (point.y - card.minY) / scale + scrollMemory.offset)
    }

    /// Loads the grid's picks; nothing when none are picked.
    private var libraryLoad: () async -> [Data] {
        let picks = libraryPicks
        let library = recentPhotos
        return { await library.data(for: picks) }
    }

    /// Loads the picks, then places them -- only if the user is still on
    /// the same pick of the same Image visit. System picker picks made
    /// meanwhile follow.
    private func importPicks(
        load: @escaping () async -> [Data],
        then: @escaping ([CanvasItem.ID]) -> Void
    ) {
        guard !importingPicks else {
            queuedImports.append(QueuedImport(load: load, then: then))
            return
        }
        importingPicks = true
        let generation = importGeneration
        Task {
            let photos = await load()
            guard generation == importGeneration else { return }
            let ids = placer.place(photos)
            importingPicks = false
            libraryPicks = []
            if ids.isEmpty {
                imageNotice = String(appCopy: "Those photos couldn't be imported. Try different ones?")
                imagePhase = .choose
            } else {
                // They land under everything else on the page: bring the
                // first one into view, wherever the page was scrolled (#167).
                // Before `then`: the editor, once the last queued pick has
                // landed, closes on the photo it was on.
                revealItem = ids.first
                then(ids)
            }
            if !queuedImports.isEmpty {
                let next = queuedImports.removeFirst()
                importPicks(load: next.load, then: next.then)
            } else {
                // Nothing left queued. If the last pick failed, its notice
                // stays up and the picks that waited on it stay on the
                // page unopened.
                landedPhotos.reset()
            }
        }
    }

    private func placeSamples() {
        #if DEBUG
        // Unselected, as the tests that ask Mira about the page expect.
        _ = placer.placeSamples()
        closeImageTool(selecting: [])
        #endif
    }

    // MARK: Photo editor (handoff screens 27-28)

    /// Lifts a photo into the editor. Never while a Mira turn runs (the
    /// editor takes the bottom cluster and would unmount its Stop); the
    /// mic stops first.
    private func openPhotoEditor(_ id: CanvasItem.ID) {
        guard !mira.isWorking, case .image(let ref) = editor.item(id)?.content else { return }
        guard !refusedForAIImage() else { return }
        cancelRecording()
        cancelDictationIfNeeded()
        backgroundPanelOpen = false
        if photoSession?.continues(id, showing: ref) != true {
            photoSession = PhotoSession(itemID: id, original: ref)
        }
        // Only this photo's session: a slow AI edit for A that lands after B
        // was opened must not mark B as edited. One that lands after A's
        // editor closed is still A's.
        let onEdited = {
            guard photoSession?.itemID == id else { return }
            photoSession?.edited = true
            notePhotoSeen(id)
        }
        // A slow edit for photo A finishing while B is open must not close
        // B's editor.
        let onClose = {
            guard editingImageItem == id else { return }
            closePhotoEditor()
        }
        // Done during an AI edit left it running: the same photo reopens on
        // that controller, never a second one beside it.
        photoEditors.open(id, onEdited: onEdited, onClose: onClose) {
            PhotoEditController(itemID: id, editor: editor, studio: imageStudio,
                                previewMatte: cutoutPreviewMatte, onEdited: onEdited, onClose: onClose)
        }
        editingImageItem = id
    }

    /// While the AI prompt has the keyboard and words in it, a tap on the page
    /// only lowers it: closing would drop the words.
    private func photoPageTapped() {
        if photoPromptFocus && !(photoEdit?.prompt.isEmpty ?? true) {
            photoPromptFocus = false
        } else {
            closePhotoEditor()
        }
    }

    /// A placed photo long-pressed open: that one photo, no walk.
    private func editOnePhoto(_ id: CanvasItem.ID) {
        photoSteps = nil
        openPhotoEditor(id)
    }

    /// #314: photos an Add, the system picker or the camera just placed
    /// open in the photo editor, the first now and the rest as each one
    /// closes. Placed first, exactly as without the editor: Skip editing
    /// only closes it. Not over a block being written -- the landing
    /// leaves the writing alone (F10A) -- nor while a Mira turn runs.
    private func editPlaced(_ ids: [CanvasItem.ID]) {
        guard editor.editingTextItemID == nil, let steps = PhotoEditSteps(ids) else { return }
        photoSteps = steps
        openPhotoEditor(steps.current)
        if editingImageItem != steps.current { photoSteps = nil }
    }

    /// Done (or Cancel, or a page tap) on a photo: walking an Add's photos,
    /// the next one still a photo on the page opens; otherwise back to the
    /// page.
    private func closePhotoEditor() {
        guard let id = editingImageItem else { return }
        if var steps = photoSteps, let next = steps.moveOn(isOnPage: isPhoto) {
            photoSteps = steps
            openPhotoEditor(next)
            if editingImageItem == next { return }
        }
        photoSteps = nil
        revealItem = id
        editingImageItem = nil
    }

    /// Skip editing: the photo on screen keeps what it has, as Done keeps
    /// it, and the ones not yet opened stay as placed.
    private func skipEditing() {
        photoSteps = nil
        closePhotoEditor()
    }

    private func isPhoto(_ id: CanvasItem.ID) -> Bool {
        if case .image = editor.item(id)?.content { return true }
        return false
    }

    /// Cancel discards this visit: its running AI edit or cutout stops, and
    /// the photo goes back to how this visit opened it -- one undoable step,
    /// none if unchanged. Edits kept with Done on an earlier visit stay.
    private func cancelPhotoEdit() {
        if let id = editingImageItem, let photoEdit, photoEdit.itemID == id {
            photoEdit.cancelVisit()
        }
        closePhotoEditor()
    }

    /// Graduates the introduction and lands on the canvas -- with `tool`
    /// opened when one was picked (Next and Go pick Background).
    private func finishToolsOnboarding(then tool: EditorMode?) {
        HintCenter.graduate(ToolsOnboarding.hintID)
        withAnimation(.easeOut(duration: 0.2)) { showsToolsOnboarding = false }
        guard let tool, !(tool == .background && backgroundPanelOpen) else { return }
        // Next turn, once the canvas is mounted: a new text block's focus
        // needs its field on screen. (Open, never toggle shut: the
        // Background tool's tap toggles.)
        Task { @MainActor in handleTool(tool) }
    }

    /// The photo session's photo as it looks now (PhotoSession.lastSeen).
    private func notePhotoSeen(_ id: CanvasItem.ID) {
        guard photoSession?.itemID == id, case .image(let ref) = editor.item(id)?.content else { return }
        photoSession?.lastSeen = ref
    }

    /// Photos that predate the vision feature -- or whose import-time
    /// describe has not landed yet -- get looked at here. Runs on page
    /// open AND before every Mira turn (bounded), so an ask never races
    /// the look.
    private func lookAtUnseenPhotos() async {
        let unseen = editor.items.compactMap { item -> (CanvasItem.ID, Data)? in
            guard case .image(let ref) = item.content,
                  ref.summary.isEmpty, !ref.fileName.isEmpty,
                  let data = imageStore.data(forFileName: ref.fileName) else { return nil }
            return (item.id, data)
        }
        guard !unseen.isEmpty else { return }
        let editor = self.editor
        let studio = self.imageStudio
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for (id, data) in unseen {
                    guard let summary = try? await studio.describe(image: data) else { continue }
                    await MainActor.run { editor.setImageSummary(itemID: id, to: summary) }
                }
            }
            group.addTask {
                // Vision takes seconds; never hold an ask hostage longer.
                try? await Task.sleep(for: .seconds(8))
            }
            await group.next()
            group.cancelAll()
        }
    }

    /// Opening a page re-measures every text block against its real font
    /// metrics -- drafted and legacy pages arrive with estimated heights.
    /// A block that grows pushes what is below it down (no undo step).
    private func remeasureTextBlocks() {
        editor.fitTextHeights { item in
            guard case .text(let block) = item.content else { return nil }
            return max(36, TextMeasure.blockHeight(
                text: block.text,
                pointSize: block.pointSize,
                fontName: block.fontName,
                width: item.size.width
            ))
        }
    }

    /// A short line over the tool bar for five seconds.
    func flashHint(_ text: String) {
        gestureHint = text
        Task {
            try? await Task.sleep(for: .seconds(5))
            if gestureHint == text { gestureHint = nil }
        }
    }

    /// Ending an editing session on a blank block removes it -- no empty
    /// husks left on the page (and no undo step burned on the cleanup).
    private func cleanUpEmptyText() {
        for item in editor.items {
            if case .text(let block) = item.content,
               block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                editor.discardAbandonedText(itemID: item.id)
            }
        }
    }
}

// MARK: - Sound recording, accessory, pending tools

extension CanvasScene {
    // MARK: Sound recording

    func startRecording() {
        guard recorder == nil else { return }
        recorderNotice = nil
        let newRecorder = recorderFactory()
        recorder = newRecorder
        Task {
            do {
                try await newRecorder.start()
                // Cancelled, or the scene left, while the mic came up (the
                // first-use permission alert): it stops now, never on unseen.
                guard holdsMic(newRecorder) else {
                    _ = try? await newRecorder.stop()
                    return
                }
                recorderState = .recording(start: .now)
            } catch {
                guard holdsMic(newRecorder) else { return }
                recorder = nil
                recorderState = .idle
                recorderNotice = error.localizedDescription
            }
        }
    }

    /// Stops and discards an in-flight recording (leaving the canvas, or
    /// switching tools mid-recording). Keeps the audio session tidy.
    func cancelRecording() {
        guard recorder != nil || !isIdle else { return }
        let abandoned = recorder
        recorder = nil
        recorderState = .idle
        Task { _ = try? await abandoned?.stop() }
    }

    private var isIdle: Bool {
        if case .idle = recorderState { return true }
        return false
    }

    /// The Voice tool's mic is live.
    var voiceRecording: Bool {
        if case .recording = recorderState { return true }
        return false
    }

    func stopRecording() {
        guard let recorder, case .recording(let start) = recorderState else { return }
        Task {
            let data = (try? await recorder.stop()) ?? Data()
            // Discarded while the recorder wound down (or a new take began):
            // this take must not land after all.
            guard case .recording(let current) = recorderState, current == start else { return }
            self.recorder = nil
            recorderState = .idle
            guard !data.isEmpty else { return }
            let measured = AudioInfo.duration(of: data)
            let elapsed = Date.now.timeIntervalSince(start)
            attach(data, duration: measured > 0 ? measured : max(1, elapsed))
        }
    }

    /// Handoff screen 09, attach first: the take goes on the page as one
    /// undo step, where its marker pulsed, and the result sheet offers
    /// Revert / Keep.
    private func attach(_ data: Data, duration: TimeInterval) {
        var clip = SoundClip(duration: duration)
        if let fileName = try? soundStore.save(data, id: clip.id) {
            clip.fileName = fileName
        }
        let id = editor.addSound(clip, at: soundLanding)
        attachedSound = AttachedSound(itemID: id, changeCount: editor.changeCount)
    }

    /// Takes the attached take off the page again -- the add is still the
    /// last change, or the sheet would have stepped aside -- so Voice can
    /// record it over.
    func revertAttachedSound() {
        guard let attachedSound, attachedSound.changeCount == editor.changeCount else { return }
        self.attachedSound = nil
        editor.undo()
    }

    // MARK: Pending tool from other scenes

    private func consumePendingTool() {
        guard let tool = pendingTool else { return }
        pendingTool = nil
        handleTool(tool)
    }

    static func timestamp(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

#if DEBUG
// MARK: - Debug state probe (-UITEST)

extension CanvasScene {
    /// What the monkey checks after every event: what the strips and the
    /// recorder show (against the microphones really on), the writing
    /// session and the words on their way, the photo editors, the undo
    /// depth, any import, and every element's frame.
    var debugState: [String: Any] {
        return [
            "scene": "canvas",
            "listening": ["text": dictating, "mira": miraListening, "voice": voiceRecording,
                          "starting": startingMic != nil],
            "recorderHeld": recorder != nil,
            "writing": editor.editingTextItemID?.uuidString ?? "",
            "writingDown": writingDown,
            "pendingTakes": pendingTakes.count,
            "photoEditing": editingImageItem?.uuidString ?? "",
            "photoStep": photoSteps.map { "\($0.position)/\($0.count)" } ?? "",
            "photoEditors": photoEditors.debugList,
            "undoDepth": editor.undoDepth,
            // The block's selection, its words' centers on screen, and the
            // last line VoiceOver heard (#238).
            "writingSelection": WrittenSelection.debugRange,
            "writingWords": WrittenSelection.debugWordCenters,
            "lastAnnouncement": UITestAnnouncement.last,
            "selected": editor.selectedItemID?.uuidString ?? "",
            "importing": importingPicks,
            "photoDragging": photoDrag.drag != nil,
            "pageWidth": editor.canvasWidth ?? MiraNoteConfig.pageWidth,
            "backdrop": editor.memory.backgroundFileName,
            "backdropDescribes": editor.memory.backgroundSummary,
            "pageColor": editor.memory.pageColorName,
            "paper": editor.memory.paper.rawValue,
            "elements": editor.items.map(Self.debugElement),
            "textOpen": TextOpenTiming.snapshot,
            "textToolsShown": textToolsShown,
            "escapeArmed": WritingEscape.armed,
            "escape": EscapeProbe.last,
            "board": [boardRow.minY, boardRow.height],
            // Mira painting's glow: breathing, or still under Reduce Motion.
            "paintGlow": applyingBackground ? (ReduceMotion.resolved(reduceMotion) ? "still" : "breathing") : ""
        ]
    }

    /// -UITEST only: `-AUDIO_INTERRUPT_AFTER <ms>` interrupts the audio
    /// session that long after a mic goes live, as a call would (#218).
    func interruptAudioIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("-UITEST") else { return }
        let delay = UserDefaults.standard.integer(forKey: "AUDIO_INTERRUPT_AFTER")
        guard delay > 0 else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delay))
            guard dictating || miraListening || voiceRecording else { return }
            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )
        }
    }

    private static func debugElement(_ item: CanvasItem) -> [String: Any] {
        var kind = "sound", text = ""
        var style: [String: Any] = [:]
        switch item.content {
        case .text(let block):
            kind = "text"
            text = String(block.text.prefix(24))
            style = ["font": block.fontName, "pointSize": block.pointSize, "color": block.colorName,
                     "fill": block.backgroundColorName]
        case .image(let ref):
            kind = "image"
            style = ["filter": ref.filterName]
        case .sticker: kind = "sticker"
        case .sound: break
        }
        return ["id": item.id.uuidString, "kind": kind, "text": text,
                "x": item.position.x, "y": item.position.y, "w": item.size.width, "h": item.size.height]
            .merging(style) { old, _ in old }
    }
}
#endif

/// Whether the keyboard a writing session raised is still on screen. Not
/// observed: kept off SwiftUI state, so the keyboard's coming and going
/// redraws nothing by itself.
@MainActor
enum TextKeyboard {
    static var up = false

    /// Tests only: the keyboard's rise goes unheard, as if none came.
    static var signalMuted: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-NO_KEYBOARD_SIGNAL")
        #else
        return false
        #endif
    }

    /// How long the tools wait for a keyboard before they show anyway.
    static var toolsWait: Duration {
        #if DEBUG
        // Tests only: a longer wait, so two opens fall well inside one.
        if ProcessInfo.processInfo.arguments.contains("-LONG_TOOLS_WAIT") { return .seconds(10) }
        #endif
        return .milliseconds(1500)
    }

    /// How long the tools wait once the field has focus. A software
    /// keyboard says it is rising about 70 ms later (130 on a first open,
    /// iPhone 17 Pro sim); a hardware one never says so on iOS 26.
    static var focusWait: Duration {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LONG_TOOLS_WAIT") { return .seconds(10) }
        #endif
        return .milliseconds(300)
    }
}
