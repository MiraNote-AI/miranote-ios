import MiraNoteKit
import SwiftUI

/// The interactive editor. The canvas is home base: Background, Voice and
/// Text act directly on it, Image and Sticker open their panel scenes, and
/// Done composes the memory (title from its most prominent text) and files it.
struct EditorFlowView: View {
    var onExit: () -> Void = {}
    /// The page Save or Home filed, and whether Save did: what follows a
    /// Save keys off that, not off `!isDraft` -- a saved page left
    /// unchanged is no draft either (#137).
    var onComplete: (Memory, _ saved: Bool) -> Void = { _, _ in }
    /// Files the page quietly WITHOUT leaving the editor -- the autosave
    /// half of "editing autosaves". Like Home, it files a changed page as a
    /// draft and a saved page left unchanged as saved (#137); once Save or
    /// Home has filed the page, it files nothing.
    var onAutosave: (Memory) -> Void = { _ in }
    /// The page the autosave filed was left blank (#282): the autosave is
    /// taken back -- a page it made goes, a page it changed is as it was.
    var onUndoAutosave: (Memory.ID) -> Void = { _ in }
    var recorderFactory: @MainActor () -> AudioRecording = { AudioRecorder() }
    var services: ServiceContainer = .mock
    /// Set only for a page drafted from a push: it is filed only once the
    /// writer touched it (or tapped Done), and `onMadePage` tells the ledger.
    var pushId: String?
    var onMadePage: (String, Memory.ID) -> Void = { _, _ in }
    /// A push draft that leaves no page -- left as it arrived, or left
    /// blank (#282): nothing of it is filed, and its photo copies go.
    var onDiscardDraft: () -> Void = {}

    @Environment(\.scenePhase) private var scenePhase
    @State private var editor: CanvasViewModel
    /// The page was filed while the app was away: from then on leaving
    /// files it again, and leaving it blank takes that filing back.
    @State private var autosaved = false
    @State private var mira: MiraCanvasCoordinator
    @State private var scene: FlowScene = .canvas
    @State private var pendingTool: EditorMode?
    /// Survives the panel-to-canvas hop: the Sticker panel fills it, the
    /// canvas empties it when the Add hop lands.
    @State private var pendingPlacement: PendingPlacement?
    /// The canvas's scroll, kept while the Sticker panel stands in for it.
    @State private var scrollMemory = CanvasScrollMemory()
    /// One photo editor per photo, beside `editor`: an AI edit kept running
    /// with Done outlives the canvas scene the Sticker scene replaces.
    @State private var photoEditors = PhotoEditors()

    /// Pass `memory` to edit an existing page; omitted, a fresh starter
    /// draft opens. `prompts`: text on it filed only once rewritten.
    init(
        memory: Memory? = nil,
        prompts: [CanvasItem.ID: String] = [:],
        onExit: @escaping () -> Void = {},
        onComplete: @escaping (Memory, _ saved: Bool) -> Void = { _, _ in },
        onAutosave: @escaping (Memory) -> Void = { _ in },
        onUndoAutosave: @escaping (Memory.ID) -> Void = { _ in },
        recorderFactory: @escaping @MainActor () -> AudioRecording = { AudioRecorder() },
        services: ServiceContainer = .mock,
        pushId: String? = nil,
        onMadePage: @escaping (String, Memory.ID) -> Void = { _, _ in },
        onDiscardDraft: @escaping () -> Void = {}
    ) {
        self.pushId = pushId
        self.onMadePage = onMadePage
        self.onDiscardDraft = onDiscardDraft
        self.onExit = onExit
        self.onComplete = onComplete
        self.onAutosave = onAutosave
        self.onUndoAutosave = onUndoAutosave
        self.recorderFactory = recorderFactory
        self.services = services
        // A fresh memory starts BLANK (v2.1) and unsaved (#137); the
        // Mira-generated draft is the recorded D3 backend gap and takes
        // over here when it lands.
        _editor = State(initialValue: CanvasViewModel(
            memory: memory?.materializedForEditing() ?? Memory(pageColorName: Memory.newPageColor, isDraft: true),
            prompts: prompts
        ))
        _mira = State(initialValue: MiraCanvasCoordinator(
            text: services.textTransform,
            chat: services.chat,
            imageStudio: services.imageStudio
        ))
    }

    var body: some View {
        content
            .id(scene)
            .transition(.opacity)
            .onChange(of: scenePhase) {
                // Autosave against app death: words survive a backgrounded
                // app being jettisoned. file() replaces by id, so the later
                // Done/Home filing never duplicates this one.
                // An untouched push draft is not worth keeping: nothing of the
                // writer's is lost by leaving it unsaved. A page emptied since
                // its autosave must not come back after an app death either.
                guard scenePhase == .background else { return }
                if editor.isBlankPage {
                    undoAutosave()
                } else if !isUntouchedPushDraft, let page = editor.autosavedMemory {
                    onAutosave(page)
                    autosaved = true
                    if let pushId { onMadePage(pushId, page.id) }
                }
            }
    }

    /// Leaving keeps the words (autosave semantics): Save and Home both
    /// file a page with anything on it -- a background alone counts; only
    /// an untouched blank page keeps nothing -- no junk "New memory"
    /// entries in the journal. Only Save files it saved (#137).
    private func finish(saving: Bool) {
        if editor.isBlankPage {
            undoAutosave()
            // A blank push draft is off the shelf (or was never on it):
            // its photo copies go too, as an untouched one's do.
            if pushId != nil { onDiscardDraft() }
            onExit()
        } else {
            let page = editor.leave(saving: saving)
            onComplete(page, saving)
            if let pushId { onMadePage(pushId, page.id) }
        }
    }

    /// A page the background autosave filed, emptied since (#282): it
    /// leaves no page with what the writer removed.
    private func undoAutosave() {
        guard autosaved else { return }
        autosaved = false
        onUndoAutosave(editor.memory.id)
    }

    /// A push draft as it arrived (`CanvasViewModel.isAsArrived`) and
    /// never filed.
    private var isUntouchedPushDraft: Bool {
        pushId != nil && !autosaved && editor.isAsArrived
    }

    /// Back: an untouched push draft leaves nothing behind; anything else
    /// is Home's filing.
    private func back() {
        if isUntouchedPushDraft {
            onDiscardDraft()
            onExit()
        } else {
            finish(saving: false)
        }
    }

    @ViewBuilder private var content: some View {
        switch scene {
        case .canvas:
            CanvasScene(
                editor: editor,
                mira: mira,
                imageStudio: services.imageStudio,
                actions: actions(back: back, done: { finish(saving: true) }),
                pendingTool: $pendingTool,
                pendingPlacement: $pendingPlacement,
                scrollMemory: scrollMemory,
                photoEditors: $photoEditors,
                recorderFactory: recorderFactory,
                transcription: services.voiceTranscription
            )
        case .sticker:
            StickerPanelScene(
                editor: editor,
                studio: services.imageStudio,
                actions: actions(back: { navigate(.canvas) }, done: { navigate(.canvas) }),
                pendingPlacement: $pendingPlacement,
                scrollMemory: scrollMemory
            )
        case .home, .imageStart, .chat, .collection, .note, .export:
            // Export left the main flow in v2.1 (share/export moves to
            // reading mode in Phase E); the scene stays catalog-only.
            EmptyView()
        }
    }

    private func actions(
        onGo: (() -> Void)? = nil,
        back: (() -> Void)? = nil,
        done: (() -> Void)? = nil
    ) -> EditorActions {
        EditorActions(
            selectMode: { select(mode: $0) },
            go: onGo ?? { navigate(.canvas) },
            leading: back ?? { navigate(.canvas) },
            done: done ?? { navigate(.canvas) }
        )
    }

    /// Background, Layout, Voice, Text and Image always act on the canvas;
    /// from the Sticker panel they carry over as a pending tool the canvas
    /// consumes on arrival.
    private func select(mode: EditorMode) {
        switch mode {
        case .sticker:
            navigate(.sticker)
        case .background, .layout, .voice, .text, .image:
            pendingTool = mode
            navigate(.canvas)
        }
    }

    private func navigate(_ next: FlowScene) {
        withAnimation(.easeInOut(duration: 0.22)) { scene = next }
    }
}

/// Home and everything it opens. Collections are real and persisted: tapping a
/// card pushes its detail; "Start a memory" opens the editor and files the
/// finished note; the ask bar opens the MiraNote AI chat, which can turn the
/// conversation into a filed memory.
struct HomeFlow: View {
    @Environment(\.services) private var services
    @State private var viewModel = HomeViewModel(store: HomeFlow.makeStore())
    @State private var route: Route?
    @State private var path = NavigationPath()
    @State private var settings = AppSettings.shared
    @State private var profile = LocalProfile(defaults: AppSettings.storeDefaults, images: HomeFlow.profileImages)
    /// A page Save just made a star (a new page, or a draft's first Save),
    /// still to land in the jar on Home (#160, #206). Edits of saved pages
    /// have their star already.
    @State private var arrivingStar: Memory.ID?
    /// Its page, cut and ready to fold over Home.
    @State private var arrivingFold: StarPaper?
    @State private var arrivingStill: SaveFold.Still?
    /// A Save's page is being cut for its fold: the editor stays up until
    /// it is ready, and a second Save meanwhile is not taken.
    @State private var cuttingFold = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// Home left a page without Save (#137): a toast says it was kept,
    /// once the editor is gone.
    @State private var draftToastPending = false
    /// A page's first Save away from Home (#276): no fold there, so a toast
    /// says the page is a star now, once the editor is gone -- naming the
    /// month's jar it went into when that is not the header's (#259).
    @State private var starToast: SaveToast.Message?
    /// Home's toast: that kept draft, or another month's jar a star went
    /// into (#259). One at a time: a new one takes the old one's place.
    @State private var toast: SaveToast.Message?
    @State private var toastDismiss: Task<Void, Never>?
    /// A toast due while no one could see it: it shows, and VoiceOver hears
    /// it, once the app is back (a fold cut short by leaving), or once the
    /// cover over Home is gone (#381).
    @State private var toastOnReturn: SaveToast.Message?
    @Environment(\.scenePhase) private var scenePhase
    /// The Mira chat the ask bar opened, kept while the user looks at a
    /// page it opened, until the user leaves it for Home (#277).
    @State private var chatVisit: ChatVisit?
    /// An editor the chat opened was left without Save: the chat comes
    /// back once the editor's cover is gone (#293).
    @State private var chatReturns = false
    /// What a chat "open X" action swaps to once its cover is gone (#299).
    @State private var chatSwap: ChatSwap?
    /// The path as Back from a page the chat opened found it: that page
    /// goes from under the chat once the chat is up, if it is still the
    /// path's last (#293).
    @State private var pageUnderChat: NavigationPath?
    /// The toast shows over the chat that is up, not on Home under it
    /// (#293).
    @State private var toastOverChat = false

    /// Where a newly finished memory is filed by default.
    static let inbox = "Daily Log"

    /// The photo trigger: its run, push records and library photos.
    /// One per launch (`shared`), however often HomeFlow is re-made.
    @State private var trigger = TriggerController.shared
    @State private var router = TriggerLaunchRouter.shared
    /// The debug entry and automatic scheduling: development builds, and
    /// TestFlight builds once the Settings switch is on (InstallSource).
    @State private var triggerGates = InstallSource.Gates.closed
    /// The ending's button turning its story into a canvas draft.
    @State private var keeper = TriggerKeep()

    /// A note addressed within its collection, for stack navigation.
    private struct NoteRef: Hashable {
        let collectionID: MemoryCollection.ID
        let noteID: Memory.ID
        /// Opened from the Mira chat, which Back returns to.
        var fromChat = false
    }

    /// A route to present, or a page to push (#299).
    private enum ChatSwap {
        case route(Route)
        case page(NoteRef)
    }

    /// UI tests keep the avatar in a folder of their own, emptied at launch
    /// like the settings' suite (`AppSettings.storeDefaults`);
    /// `-KEEP_SETTINGS` keeps it (a test's own relaunch).
    private static let profileImages: ImageFileStore = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("UITestProfile", isDirectory: true)
            if !ProcessInfo.processInfo.arguments.contains("-KEEP_SETTINGS") {
                try? FileManager.default.removeItem(at: folder)
            }
            return ImageFileStore(directory: folder)
        }
        #endif
        return LocalProfile.defaultImages
    }()

    /// UI tests drive Mira with scripted services so working, stop, and
    /// failure states are deterministic; otherwise the app's own container
    /// is used. Either way each service asks for AI consent first (#151).
    static func editorServices(base: ServiceContainer) -> ServiceContainer {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            return ServiceContainer.uiTestScripted.asking(.shared)
        }
        #endif
        return base.asking(.shared)
    }

    /// UI tests record with a canned in-memory recorder (no mic permission),
    /// at full level so the live bars draw the handoff's pattern. A mic that
    /// is slow to come up is `-MIC_START_DELAY <ms>`; `-TIME_TAKES` times
    /// each take.
    @MainActor static func makeRecorder() -> AudioRecording {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            let delay = UserDefaults.standard.integer(forKey: "MIC_START_DELAY")
            let mock = MockAudioRecorder(recordingLevel: 1, startDelay: .milliseconds(delay))
            return ProcessInfo.processInfo.arguments.contains("-TIME_TAKES") ? UITestTimedRecorder(mock) : mock
        }
        #endif
        return AudioRecorder()
    }

    /// UI tests save to a stub Photos library (no permission prompt) that
    /// succeeds, or refuses under `-PHOTOS-DENIED`.
    static func makePhotoSaver() -> PhotoSaver {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITEST") {
            let denied = arguments.contains("-PHOTOS-DENIED")
            return PhotoSaver { _ in !denied }
        }
        #endif
        return .library
    }

    /// A Save: the page's star is baked from the page as it is now
    /// (#206). The first Save that makes a page a star -- a new page, or a
    /// draft never saved -- folds it into the jar, when Home shows the jar
    /// (under Reduce Motion it cross-fades to its star).
    private func saved(_ memory: Memory, wasStar: Bool) {
        // A Save over Home ends the chat that opened its page.
        if path.isEmpty { endChatVisit() }
        let arrival = StarFold.arrival(saved: true, wasStar: wasStar, onHome: path.isEmpty,
                                       reduceMotion: ReduceMotion.resolved(systemReduceMotion))
        guard arrival != .none else {
            Task { await StarFace.bake(memory) }
            starToast = wasStar ? nil : monthJarToast(for: memory) ?? .savedToJar
            closeEditor()
            return
        }
        // The page is cut off the main actor; the fold takes over from the
        // editor once it is. It keeps its star once it has landed.
        cuttingFold = true
        Task { @MainActor in
            // The jar's still for the fold is drawn meanwhile: its first
            // frame draws it.
            async let still = SaveFold.still(of: HomeView.jarPile(in: viewModel.library), newStar: memory.id)
            arrivingFold = await StarFace.paper(for: memory)
            arrivingStill = await still
            if arrivingFold == nil { await StarFace.bake(memory) }
            arrivingStar = memory.id
            cuttingFold = false
            closeEditor()
            #if DEBUG
            // `-OPEN-JAR-MID-FOLD`: the jar opens 0.5 s into the fold with
            // no tap on Home, as a VoiceOver activation does (UI tests).
            if ProcessInfo.processInfo.arguments.contains("-OPEN-JAR-MID-FOLD"), arrivingFold != nil {
                try? await Task.sleep(for: .milliseconds(500))
                path.append(StarJarRoute())
            }
            #endif
        }
    }

    /// The editor's cover goes: at once when the fold takes over from it
    /// (its first frame is the editor's page), else sliding away.
    private func closeEditor() {
        guard arrivingFold != nil else {
            route = nil
            return
        }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { route = nil }
    }

    var body: some View {
        NavigationStack(path: $path) {
            HomeView(
                viewModel: viewModel,
                onStart: { route = .editor },
                onAsk: startChatVisit,
                onOpenCollection: { path.append($0) },
                onOpenPage: { path.append(NoteRef(collectionID: $0.collection.id, noteID: $0.memory.id)) },
                onOpenTrash: { path.append(TrashRoute()) },
                onOpenStarJar: { path.append(StarJarRoute()) },
                onOpenSettings: { path.append(AccountRoute.settings) },
                onOpenProfile: { path.append(AccountRoute.profile) },
                triggerEntry: openTriggerGates.showsDebugEntry ? TriggerDebugEntry(controller: trigger) : nil,
                arrivingStar: arrivingStar.flatMap(viewModel.memory),
                arrivingFold: arrivingFold,
                arrivingStill: arrivingStill,
                onStarLanded: starLanded,
                covered: route != nil
            )
            .navigationBarHidden(true)
            .navigationDestination(for: MemoryCollection.self) { collection in
                CollectionDetailView(
                    viewModel: viewModel,
                    collectionID: collection.id,
                    onBack: { path.removeLast() },
                    onOpenNote: { path.append(NoteRef(collectionID: collection.id, noteID: $0.id)) },
                    onNewMemory: { route = .editorIn(journal: collection.id) }
                )
                .navigationBarHidden(true)
            }
            .navigationDestination(for: NoteRef.self) { ref in
                if let memory = viewModel.note(ref.noteID, in: ref.collectionID) {
                    ReadingView(
                        memory: memory,
                        onBack: { ref.fromChat ? backToChat() : path.removeLast() },
                        onEdit: { route = .editMemory(memory) },
                        photoSaver: Self.makePhotoSaver()
                    )
                    .navigationBarHidden(true)
                    // Back to the chat that opened it: the edge swipe too,
                    // not UIKit's pop onto Home (#293).
                    .edgeSwipe(ref.fromChat ? backToChat : nil)
                }
            }
            .navigationDestination(for: StarJarRoute.self) { _ in
                StarJarView(
                    viewModel: viewModel,
                    onBack: { path.removeLast() },
                    onOpenNote: { star, style in
                        let ref = NoteRef(collectionID: star.collectionID, noteID: star.id)
                        guard style == .instant else {
                            path.append(ref)
                            return
                        }
                        var instant = Transaction()
                        instant.disablesAnimations = true
                        withTransaction(instant) { path.append(ref) }
                    }
                )
                .navigationBarHidden(true)
            }
            .navigationDestination(for: TrashRoute.self) { _ in
                RecentlyDeletedView(
                    viewModel: viewModel,
                    onBack: { path.removeLast() }
                )
                .navigationBarHidden(true)
            }
            .navigationDestination(for: AccountRoute.self) { route in
                Group {
                    switch route {
                    case .settings:
                        SettingsView(
                            settings: settings,
                            photoTriggerOptIn: triggerGates.offersOptIn ? $trigger.optedIn : nil,
                            onBack: { path.removeLast() },
                            onOpenAppearance: { path.append(AccountRoute.appearance) },
                            onOpenLanguage: { path.append(AccountRoute.language) }
                        )
                    case .appearance:
                        AppearanceView(settings: settings, onBack: { path.removeLast() })
                    case .language:
                        LanguageView(settings: settings, onBack: { path.removeLast() })
                    case .profile:
                        ProfileView(profile: profile, onBack: { path.removeLast() })
                    case .blocked:
                        BlockedPeopleView(onBack: { path.removeLast() })
                    }
                }
                .navigationBarHidden(true)
            }
        }
        .overlay(alignment: .bottom) { homeToast }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, let message = toastOnReturn else { return }
            show(message)
        }
        // A page the chat opened that goes some other way than its Back or
        // its edge swipe (both `backToChat`, #293), popped by UIKit itself:
        // back to the chat all the same (#277).
        .onChange(of: path.isEmpty) {
            if path.isEmpty, chatVisit != nil, route == nil { route = .chat }
        }
        // Shared collections pull when the app comes back and Home appears; a share link waits for covers.
        .sharedCollections(onHome: path.isEmpty && route == nil, coverUp: route != nil || keeper.switching,
                           path: $path) { route = .editorInShared(collection: $0, together: $1) }
        // Edit on a page made together, and what follows its Save (ios #340).
        .sharedPageEditing(journal: viewModel)
        // The Appearance setting, applied live (a choice redraws at once).
        .environment(\.theme, Theme(appearance: settings.appearance))
        // Pages the bin let go of at launch take their photos, sounds and
        // stars along. The media first: pages it puts back in the bin
        // (favorites unreadable) keep their stars.
        .task {
            viewModel.forgetPurgedMedia(
                images: ImageFileStore(), sounds: SoundFileStore(), favorites: .forCurrentProcess()
            )
            StarFace.forget(allBut: viewModel.library)
        }
        .task {
            guard Self.triggerEntryAllowed else { return }
            triggerGates = await trigger.resolveGates { await InstallSource.live() }
        }
        .triggerLifecycle(trigger, enabled: openTriggerGates.schedulesAutomatically)
        // A tapped push, also one that launched the app: open it once Home is
        // up and no other cover (an editor, chat, a story) is on screen.
        .task(id: PendingPushKey(pushId: router.pending, coverUp: route != nil || keeper.switching)) {
            await openPendingPush()
        }
        #if DEBUG
        .task { openStrayChat() }
        .background { ChatPhotoFilesProbe() }
        .background { ImageFilesProbe() }
        .background { TriggerScheduleProbe(controller: trigger) }
        // Under a cover the scene's own probe shows too; nothing here listens.
        .background(DebugStateProbe {
            ["scene": "home", "listening": [String: Bool](), "starArriving": arrivingStar != nil]
        })
        #endif
        .fullScreenCover(item: $route, onDismiss: coverGone) { presented in
            switch presented {
            case .editor, .editorIn, .editorInShared:
                let journal = presented.journal
                EditorFlowView(
                    onExit: leaveEditor,
                    onComplete: { memory, saved in
                        guard !cuttingFold else { return }
                        // Saved in a shared collection: it goes there, not the journal (ios #320).
                        if saved, let shared = presented.sharedCollection,
                           SharedCopies.save(memory, startedIn: shared, together: presented.sharedTogether,
                                             journal: viewModel) { return leaveEditor() }
                        viewModel.file(memory, inCollection: journal, orTitled: Self.inbox)
                        draftToastPending = memory.isDraft
                        // Only Home shows the jar, and only a saved page
                        // earns a star: a page saved over a collection, or
                        // left as a draft, lands without the flight.
                        if saved { self.saved(memory, wasStar: false) } else { leaveEditor() }
                    },
                    onAutosave: { viewModel.file($0, inCollection: journal, orTitled: Self.inbox) },
                    onUndoAutosave: { viewModel.unfile($0) },
                    recorderFactory: Self.makeRecorder,
                    services: Self.editorServices(base: services)
                )
                // The editor, its tools and Mira chat stay on System.
                .environment(\.theme, Theme(appearance: .system))
            case .editMemory(let memory), .draft(let memory, _, _):
                EditorFlowView(
                    memory: memory,
                    prompts: Self.prompts(of: presented),
                    onExit: leaveEditor,
                    onComplete: { edited, saved in
                        guard !cuttingFold else { return }
                        viewModel.file(edited, underCollectionTitled: Self.inbox)
                        draftToastPending = edited.isDraft
                        if saved { self.saved(edited, wasStar: memory.hasBeenSaved) } else { leaveEditor() }
                    },
                    onAutosave: { viewModel.file($0, underCollectionTitled: Self.inbox) },
                    // A page from the shelf goes back as it opened; a draft
                    // was never on it.
                    onUndoAutosave: { id in
                        if case .editMemory = presented {
                            viewModel.file(memory, underCollectionTitled: Self.inbox)
                        } else {
                            viewModel.unfile(id)
                        }
                    },
                    recorderFactory: Self.makeRecorder,
                    services: Self.editorServices(base: services),
                    pushId: Self.pushId(of: presented),
                    onMadePage: { trigger.madePage($0, pageId: $1) },
                    // The page as drafted: its photo copies are the draft's
                    // own -- kept while the shelf holds the page (a Save
                    // filed it, the editor still up for its fold).
                    onDiscardDraft: {
                        if viewModel.memory(memory.id) == nil { TriggerDraftMaker.discard(memory) }
                    }
                )
                .environment(\.theme, Theme(appearance: .system))
            case .trigger(let opening):
                triggerStory(opening)
            case .chat:
                if let chatVisit {
                    MiraChatView(
                        visit: chatVisit,
                        toast: toastOverChat ? toast : nil,
                        onExit: {
                            endChatVisit()
                            route = nil
                        },
                        onOpenCanvas: {
                            chatSwap = .route(.editor)
                            route = nil
                        },
                        onOpenPage: { hit in
                            chatSwap = .page(NoteRef(collectionID: hit.collectionID, noteID: hit.memory.id,
                                                     fromChat: true))
                            route = nil
                        },
                        onOpenDraft: { draft, message in
                            // Back in the chat, a card opened before opens
                            // the page it made, as kept.
                            let kept = chatVisit.draftPages[message].flatMap(viewModel.memory)
                            let page = kept ?? Memory(title: draft.title, body: draft.body,
                                                     pageColorName: Memory.newPageColor, isDraft: true)
                            chatVisit.draftPages[message] = page.id
                            // A kept page is edited as one from the shelf:
                            // emptied after an autosave, it goes back as
                            // it opened, never off the shelf (#282).
                            chatSwap = .route(kept == nil ? .draft(page) : .editMemory(page))
                            route = nil
                        }
                    )
                    .environment(\.theme, Theme(appearance: .system))
                    .onCoverUp(chatCameUp)
                } else {
                    // No chat to show (no way here leaves one): the cover
                    // closes as soon as it is up, not left empty (#293).
                    Color.clear.onCoverUp { if chatIsUp, chatVisit == nil { route = nil } }
                }
            }
        }
    }
}

extension HomeFlow {
    /// Text the page `route` opens holds only to prompt the writer.
    private static func prompts(of route: Route) -> [CanvasItem.ID: String] {
        if case .draft(_, let prompts, _) = route { return prompts }
        return [:]
    }

    /// The push `route` was drafted from, if any.
    private static func pushId(of route: Route) -> String? {
        if case .draft(_, _, let pushId) = route { return pushId }
        return nil
    }

    /// UI tests launch with `-UITEST` for a fresh, non-persistent seed each run.
    /// The trigger's (`-UITEST-TRIGGER`), and others that kill the app
    /// (`-UITEST-FILE-STORE`), save to a file of their own, emptied at
    /// launch unless `-KEEP_SETTINGS`, so a saved draft survives a relaunch.
    private static func makeStore() -> CollectionStore {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITEST-TRIGGER") || arguments.contains("-UITEST-FILE-STORE") {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-trigger-collections.json")
            if !arguments.contains("-KEEP_SETTINGS") { try? FileManager.default.removeItem(at: file) }
            return FileCollectionStore(url: file)
        }
        if arguments.contains("-UITEST") {
            var seed = MemoryCollection.seed
            // `-JAR_STARS <n>`: n more pages this month, a crowd in the jar.
            let extra = UserDefaults.standard.integer(forKey: "JAR_STARS")
            seed[0].memories += (0..<extra).map { index in
                Memory(title: "Star \(index + 1)")
            }
            return InMemoryCollectionStore(collections: seed)
        }
        #endif
        return FileCollectionStore()
    }

    /// The install's gates with the Settings switch read in: turning it on
    /// or off redraws Home and starts or stops the lifecycle at once.
    private var openTriggerGates: InstallSource.Gates {
        triggerGates.applying(optedIn: trigger.optedIn)
    }

    /// UI tests keep their Home as it was, unless they test the trigger.
    private static var triggerEntryAllowed: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITEST") { return arguments.contains("-UITEST-TRIGGER") }
        // The unit tests' host app: no prompts, no live library or backend.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return false }
        #endif
        return true
    }

    /// The push in `router.pending`: its saved record, with the photos still
    /// in the library -- three or more play; fewer, Home stays quietly
    /// (handoff 7.6, D4). Never regroups, never asks the backend. A push
    /// that made a page still on the shelf opens that page instead.
    ///
    /// While another cover is up (a page being edited, chat, another
    /// story) the push waits in `router.pending` and opens once that cover
    /// has closed: tearing it down would lose an unsaved page. An alert or
    /// a sheet on Home holds it the same way (a cover asked for under one
    /// never shows), and it leaves `router.pending` only once its story is
    /// on screen.
    private func openPendingPush() async {
        guard let pushId = router.pending, keeper.mayOpenPush(coverUp: route != nil) else { return }
        let records = trigger.records
        guard let record = pushId == "latest" ? records.latest() : records.record(pushId) else {
            return finishPending(pushId)
        }
        let present = await trigger.photos.existing(Array(record.photoIds.values))
        let numbers = Set(record.photoIds.filter { present.contains($0.value) }.keys)
        let memory = record.memory.replacingMissing(present: numbers)
        let made = await trigger.madePage(of: record.pushId)
        // Too few photos for a story: Home stays quietly, unless the push
        // made a page, which keeps copies of its photos.
        guard memory != nil || made != nil else { return finishPending(pushId) }
        // A cover may have opened, or a newer push arrived, while the library
        // was asked: then this one waits (or gives way) and runs again.
        guard await RootPresentation.waitUntilBare(),
              keeper.mayOpenPush(coverUp: route != nil), router.pending == pushId else { return }
        // A push already kept opens the page it made, not its story with
        // Keep again (a second page); a page since deleted lets it be kept
        // again.
        if let made, let shelf = viewModel.collections.first(where: { $0.memories.contains { $0.id == made } }) {
            finishPending(pushId)
            path.append(NoteRef(collectionID: shelf.id, noteID: made))
            return
        }
        guard let memory else { return finishPending(pushId) }
        route = .trigger(TriggerOpening(pushId: record.pushId, memory: memory, photoIds: record.photoIds,
                                        bucketId: record.bucketId, request: pushId))
    }

    /// The story of an opened push, its menu and ending wired to the scheduler.
    private func triggerStory(_ opening: TriggerOpening) -> some View {
        PhotoTriggerView(memory: opening.memory, bucketName: opening.bucketName,
                         allowsFewer: opening.allowsFewer, photoIds: opening.photoIds,
                         library: trigger.photos, onClose: { route = nil },
                         onKeep: { keepTrigger($0, opening: opening) },
                         onMenu: { trigger.menu($0, pushId: opening.pushId) },
                         onNotThisTheme: { await trigger.notThisTheme(opening.pushId) },
                         onFinished: { trigger.storyFinished(opening.pushId) })
            .onAppear { if let request = opening.request { finishPending(request) } }
    }

    /// Clears `pushId` from the router -- never a newer push that came in
    /// meanwhile (two quick taps).
    private func finishPending(_ pushId: String) {
        if router.pending == pushId { router.pending = nil }
    }

    /// The ending's button: the photos and words as a canvas draft, opened
    /// only over the story that asked for it (`TriggerKeep`).
    private func keepTrigger(_ memory: TriggerMemory, opening: TriggerOpening) {
        let photos = trigger.photos
        let covers = TriggerKeep.Covers(
            story: { storyOnScreen },
            isEmpty: { route == nil },
            close: { route = nil },
            open: { route = .draft($0.page, prompts: $0.prompts, pushId: opening.pushId) },
            discard: { TriggerDraftMaker.discard($0.page) }
        )
        Task { @MainActor in
            await keeper.keep(opening.id, make: {
                await TriggerDraftMaker.make(memory, photoIds: opening.photoIds, photos: photos)
            }, covers: covers)
        }
    }

    /// The story on screen, if the cover is one.
    private var storyOnScreen: UUID? {
        if case .trigger(let opening) = route { return opening.id }
        return nil
    }
}

/// The Mira chat's visit (#277): a page the chat opened goes back to it.
extension HomeFlow {
    /// The ask bar: a new chat. Same swap as the editor: -UITEST talks to
    /// the scripted chat so replies (and drafts) are deterministic.
    private func startChatVisit() {
        endChatVisit()
        let chat = Self.editorServices(base: services)
        chatVisit = ChatVisit(
            service: chat.chat,
            transcription: chat.voiceTranscription,
            studio: chat.imageStudio,
            recorderFactory: Self.makeRecorder,
            findPages: { LibrarySearch.find($0, in: viewModel.library) }
        )
        route = .chat
    }

    /// The chat is left for Home: its transcript goes, its photos, and a
    /// swap it asked for.
    private func endChatVisit() {
        chatVisit?.viewModel.discardSentPhotos()
        chatVisit = nil
        chatReturns = false
        chatSwap = nil
        // A toast over the chat goes with it, not into the next chat.
        if toastOverChat { toast = nil }
        toastOverChat = false
    }

    /// Reading's Back, and its edge swipe, to the chat that opened the
    /// page: the chat comes up over it, and Reading goes from under it once
    /// the chat is all the way up (`chatCameUp`), so Home never shows. With
    /// no chat to go back to, a plain Back (#293).
    private func backToChat() {
        guard chatVisit != nil else {
            if !path.isEmpty { path.removeLast() }
            return
        }
        pageUnderChat = path
        route = .chat
    }

    /// An editor goes without Save: one the chat opened goes back to it
    /// once its cover is gone (`coverGone`); any other to the screen under
    /// it.
    private func leaveEditor() {
        route = nil
        chatReturns = chatVisit != nil && path.isEmpty
    }

    /// A cover is gone. After an editor the chat opened, the chat comes
    /// back, its toast held for it -- only onto Home with nothing opened
    /// over it meanwhile: a cover or a page opened then stays (#293). The
    /// chat's own swaps likewise, and one that gives way ends the chat
    /// (#299). Else a toast due shows now.
    private func coverGone() {
        if chatReturns {
            chatReturns = false
            #if DEBUG
            openInTheGap()
            #endif
            if route == nil, path.isEmpty, chatVisit != nil {
                route = .chat
                return
            }
            // As for a skipped swap, below.
            endChatVisit()
        } else if let chatSwap {
            self.chatSwap = nil
            #if DEBUG
            openInTheSwapGap()
            #endif
            if route == nil, path.isEmpty {
                switch chatSwap {
                case .route(let next): route = next
                case .page(let ref): path.append(ref)
                }
                return
            }
            // Left for what took the screen: no way back to it remains, and
            // a live visit would bring it back on Home's next pop or editor.
            endChatVisit()
        }
        showPendingToast()
    }

    /// The chat's cover is up. The page it opened goes from under it,
    /// unless the path has changed since Back; a toast held for the chat
    /// shows over it (#293).
    private func chatCameUp() {
        if let under = pageUnderChat {
            pageUnderChat = nil
            if path == under, !path.isEmpty {
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { path.removeLast() }
            }
        }
        showPendingToast()
    }

    /// Whether the chat's cover is the one up (or coming up).
    private var chatIsUp: Bool {
        if case .chat = route { return true }
        return false
    }

    #if DEBUG
    /// UI tests' chat with no visit (`ChatVisitHooks.atLaunch`): its cover,
    /// or a page that goes back to it.
    private func openStrayChat() {
        ChatVisitHooks.atLaunch(openCover: { route = .chat }, openPage: {
            guard let shelf = viewModel.collections.first(where: { !$0.memories.isEmpty }),
                  let page = shelf.memories.first else { return }
            path.append(NoteRef(collectionID: shelf.id, noteID: page.id, fromChat: true))
        })
    }

    /// `coverInTheGap`'s stand-in: a blank page as a cover, or a shelf page pushed.
    private func openInTheGap() {
        guard let shelf = viewModel.collections.first(where: { $0.title == "Food Diary" }),
              let page = shelf.memories.first else { return }
        ChatVisitHooks.coverInTheGap(homeIsBare: route == nil, openCover: { route = .editor },
                                     pushPage: { path.append(NoteRef(collectionID: shelf.id, noteID: page.id)) })
    }

    /// `coverInTheSwapGap`'s stand-in, a shelf page: as a cover, or pushed (#299).
    private func openInTheSwapGap() {
        guard let shelf = viewModel.collections.first(where: { $0.title == "Food Diary" }),
              let page = shelf.memories.first else { return }
        ChatVisitHooks.coverInTheSwapGap(homeIsBare: route == nil, openCover: { route = .editMemory(page) },
                                         pushPage: { path.append(NoteRef(collectionID: shelf.id, noteID: page.id)) })
    }
    #endif
}

/// Home's toasts, "Kept as draft" (#137), another month's star jar
/// (#259) and a star saved away from Home (#276), and the star's landing
/// that may show one, kept out of HomeFlow's body.
extension HomeFlow {
    /// The export toast's look; taps go through to the screen under it.
    /// Each message is a toast of its own, which VoiceOver hears. One that
    /// showed over the chat is the chat's alone (#293).
    @ViewBuilder private var homeToast: some View {
        if let toast, !toastOverChat {
            SaveToast(message: toast)
                .id(toast)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }

    /// Not under the editor as it slides away: the toast's two seconds,
    /// and its spoken line, start once it is gone.
    private func showPendingToast() {
        if let starToast {
            self.starToast = nil
            show(starToast)
        } else if draftToastPending {
            draftToastPending = false
            show(.keptAsDraft)
        } else if let toastOnReturn {
            show(toastOnReturn)
        }
    }

    /// The star is in: the fold has played (the jar docked back), or a tap
    /// or leaving cut it short. Its dress first (a frame or two, once the
    /// jar has docked), so Home's jar redraws with it and the jar it may
    /// be opening does not bake the page again. A star dated another month
    /// went into that month's jar, not the header's: the toast names it now,
    /// the fold over, not as the star fades at the mouth, where the jar on
    /// its stage stands over the toast's place (#259).
    private func starLanded() {
        if let arrivingStar, let memory = viewModel.memory(arrivingStar) {
            if let arrivingFold { StarFace.keep(arrivingFold, for: arrivingStar) }
            if let toast = monthJarToast(for: memory) { show(toast) }
        }
        arrivingStar = nil
        arrivingFold = nil
        arrivingStill = nil
    }

    /// "Saved to October's star jar" for a star dated another month, which
    /// went into that month's jar, not the header's (#259); nil for the
    /// header's month. Home's landing and a Save away from Home both say it.
    private func monthJarToast(for memory: Memory) -> SaveToast.Message? {
        guard let month = StarJar.otherMonth(for: memory.memoryDate, now: .now) else { return nil }
        let locale = AppSettings.shared.language.locale
        return .savedToMonthJar(StarJar.monthName(of: month, now: .now, locale: locale))
    }

    /// Shows `message` for two seconds, in place of any toast showing --
    /// over the chat when the chat is up (#293). With the app away, or
    /// another cover up (or about to be: `keeper.switching`), it is held in
    /// `toastOnReturn` (#381).
    private func show(_ message: SaveToast.Message) {
        guard scenePhase == .active, !keeper.switching, route == nil || chatIsUp else {
            toastOnReturn = message
            return
        }
        toastOnReturn = nil
        toastDismiss?.cancel()
        toastOverChat = chatIsUp
        withAnimation(.spring(duration: 0.3)) { toast = message }
        toastDismiss = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }
}
