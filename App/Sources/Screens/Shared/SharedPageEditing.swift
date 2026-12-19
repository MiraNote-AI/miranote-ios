import MiraNoteKit
import SwiftUI

/// Edit on a page made together (ios #340, design.md 1.6 and 2.1): the
/// reader asks for the editor here, and HomeFlow presents it over
/// everything (`sharedPageEditing`), as it does its own editors.
@MainActor
@Observable
final class SharedEditRequest {
    static let shared = SharedEditRequest()
    /// The editor to open.
    var opening: SharedEditOpening?
    /// A line to show once the editor's cover has gone.
    var toast: String?
}

extension View {
    /// HomeFlow's: the editor on a page made together, the toasts that
    /// follow it ("Sam also changed this page. Both changes are kept.",
    /// "Kept as draft"), and edits whose page went filed in `journal`'s
    /// Daily Log, once each.
    func sharedPageEditing(journal: HomeViewModel) -> some View {
        modifier(SharedPageEditing(journal: journal))
    }
}

private struct SharedPageEditing: ViewModifier {
    let journal: HomeViewModel
    @Environment(\.services) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var request = SharedEditRequest.shared
    @State private var shown: String?
    @State private var dismissal: Task<Void, Never>?

    private var engine: SharingEngine? { SharedCollections.engine }

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $request.opening, onDismiss: showWaitingToast) { opening in
                SharedPageEditor(opening: opening, journal: journal, services: services)
            }
            .overlay(alignment: .bottom) {
                if let shown {
                    SharedToast(text: shown)
                        .id(shown)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: engine?.mergeNotices.first?.id) { showMergeNotice() }
            .onChange(of: request.toast) { if request.opening == nil { showWaitingToast() } }
            .task(id: engine?.library.rescues.map(\.id)) { fileRescues() }
            .onChange(of: engine?.droppedDrafts.count) { forgetDroppedDrafts() }
    }

    private func showWaitingToast() {
        guard let text = request.toast else { return showMergeNotice() }
        request.toast = nil
        show(text)
    }

    /// "Sam also changed this page", once the editor has gone.
    private func showMergeNotice() {
        guard request.opening == nil, let engine, let notice = engine.mergeNotices.first,
              let taken = engine.takeMergeNotice(for: notice.pageID) else { return }
        show(SharedEditText.merged(taken, in: engine.library.collection(taken.collectionID)))
    }

    /// Edits whose page went (deleted, purged, or its collection went):
    /// each becomes a page in Daily Log with its files, said once.
    private func fileRescues() {
        guard let engine else { return }
        for rescue in engine.rescues {
            journal.file(SharedRescueFiling.journalPage(rescue, media: engine.mediaDirectory), inCollection: nil,
                         orTitled: HomeFlow.inbox)
            engine.rescued(rescue.id)
            let page = rescue.pageTitle, place = rescue.collectionTitle, inbox = HomeFlow.inbox
            show(String(appCopy: "\(page) is no longer in \(place). Your changes are in \(inbox)."))
        }
    }

    /// Drafts whose page the writer deleted here (ios #350): the files the
    /// editor added to them leave the journal's folders, unless a journal
    /// page, a favorite or something shared still names them.
    private func forgetDroppedDrafts() {
        guard let engine else { return }
        for draft in engine.takeDroppedDrafts() {
            journal.forgetFiles(of: draft, images: ImageFileStore(), sounds: SoundFileStore(),
                                favorites: .forCurrentProcess(), keeping: engine.namedFiles)
        }
    }

    private func show(_ text: String) {
        dismissal?.cancel()
        withAnimation(.spring(duration: 0.3)) { shown = text }
        dismissal = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { shown = nil }
        }
    }
}

/// The full editor on a page made together: a working copy of the page
/// (or the draft kept here), its files found in `Shared/media`. While it
/// is open the writer is said to be editing and the page is pulled every
/// 10 s; a save by someone else shows a quiet banner and is merged on
/// Save, never mid-edit, so undo stays as it is. Autosave and leaving
/// without Save keep a draft on this phone; Save queues the page.
struct SharedPageEditor: View {
    let opening: SharedEditOpening
    let journal: HomeViewModel
    let services: ServiceContainer

    private var engine: SharingEngine? { SharedCollections.engine }

    var body: some View {
        EditorFlowView(
            memory: opening.memory,
            onExit: close,
            onComplete: complete,
            onAutosave: { engine?.keepDraft($0, of: opening) },
            // Emptied after an autosave: the draft it kept goes, unless it
            // opened from one.
            onUndoAutosave: { _ in if !opening.fromDraft { engine?.dropDraft(of: opening.pageID) } },
            recorderFactory: HomeFlow.makeRecorder,
            services: HomeFlow.editorServices(base: services)
        )
        .overlay(alignment: .bottom) { banner }
        // The editor, its tools and Mira chat stay on System, as HomeFlow's.
        .environment(\.theme, Theme(appearance: .system))
        .onAppear {
            engine?.editorOpened(opening)
            #if DEBUG
            UITestSharedEditing.editorAppeared(opening.pageID)
            #endif
        }
        .onDisappear { engine?.editorClosed() }
        #if DEBUG
        .background { SharedEditingProbe() }
        #endif
    }

    /// "Sam saved changes. They'll be merged when you save." (design.md 2.3)
    @ViewBuilder private var banner: some View {
        if let engine, let saver = engine.savedMeanwhile(opening) {
            SharedEditorBanner(text: SharedEditText.savedMeanwhile(
                saver, in: engine.library.collection(opening.collectionID)))
        }
    }

    private func close() {
        SharedEditRequest.shared.opening = nil
    }

    /// Save: the page is copied and queued, and the editor goes at once;
    /// a page too big to share stays as a draft here and says so. Leaving
    /// without Save keeps a changed page as a draft, as the journal does.
    private func complete(_ memory: Memory, saved: Bool) {
        guard saved else {
            if memory.isDraft {
                engine?.keepDraft(memory, of: opening)
                SharedEditRequest.shared.toast = String(appCopy: "Kept as draft")
            }
            return close()
        }
        close()
        let opening = opening, journal = journal
        Task {
            do {
                _ = try await SharedCopies.saveEdit(memory, of: opening, journal: journal)
            } catch {
                SharedCollections.engine?.keepDraft(memory, of: opening)
                SharedEditRequest.shared.toast = SharedCopies.text(error)
            }
        }
    }
}

/// The editor's quiet banner: just above its tool row, on the paper's
/// glass, where it covers least of the page.
struct SharedEditorBanner: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "arrow.triangle.2.circlepath")
            .font(.miraCaption)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Palette.onInk.opacity(0.94))
                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline)))
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.bottom, 124)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .accessibilityIdentifier("shared.editor.banner")
    }
}

/// A shared page's toast: the save receipt's capsule, two lines allowed.
struct SharedToast: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(Sans.font(size: 14, weight: 700))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .foregroundStyle(Color.white)
            .background(
                RoundedRectangle(cornerRadius: 19)
                    .fill(Color(hex: 0x211F1A))
                    .shadow(color: Color(hex: 0x1F1A14).opacity(0.16), radius: 11, y: 8)
            )
            .padding(.horizontal, Metrics.screenPadding)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("shared.toast")
            .onAppear {
                AccessibilityNotification.Announcement(text).post()
                #if DEBUG
                UITestAnnouncement.said(text)
                #endif
            }
    }
}

/// What the editor and its toasts say of other people's saves.
@MainActor
enum SharedEditText {
    /// "Sam saved changes. They'll be merged when you save."
    static func savedMeanwhile(_ saver: String, in collection: SharedCollection?) -> String {
        guard !saver.isEmpty, let collection else {
            return String(appCopy: "Someone saved changes. They'll be merged when you save.")
        }
        let name = SharedNames.first(saver, in: collection)
        return String(appCopy: "\(name) saved changes. They'll be merged when you save.")
    }

    /// "Sam also changed this page. Both changes are kept." Two or more
    /// people: "Ann and Sam also changed this page. All the changes are
    /// kept." Nobody named: "Someone else ...".
    static func merged(_ notice: SharedMergeNotice, in collection: SharedCollection?) -> String {
        let names = collection.map { collection in notice.savers.map { SharedNames.first($0, in: collection) } } ?? []
        guard let only = names.first else {
            return String(appCopy: "Someone else also changed this page. Both changes are kept.")
        }
        if names.count == 1 { return String(appCopy: "\(only) also changed this page. Both changes are kept.") }
        return String(appCopy: "\(SharedNames.joined(names)) also changed this page. All the changes are kept.")
    }
}

/// An edit whose page went, as a journal page: its files copied out of
/// `Shared/media` into the journal's folders under new names (a draft's
/// own new files are there already), a new page id, saved or a draft as
/// the edit was.
@MainActor
enum SharedRescueFiling {
    static func journalPage(_ rescue: SharedRescue, media: URL) -> Memory {
        let images = ImageFileStore(), sounds = SoundFileStore()
        var renamed: [String: String] = [:]
        func own(_ name: String, sound: Bool) -> String {
            guard !name.isEmpty else { return name }
            if let done = renamed[name] { return done }
            let shared = media.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: shared) else { return name }
            let copied = (try? sound ? sounds.save(data, id: UUID()) : images.save(data, id: UUID())) ?? name
            renamed[name] = copied
            return copied
        }
        var memory = rescue.memory
        for index in memory.items.indices {
            switch memory.items[index].content {
            case .image(var ref):
                ref.fileName = own(ref.fileName, sound: false)
                memory.items[index].content = .image(ref)
            case .sticker(var sticker):
                sticker.fileName = own(sticker.fileName, sound: false)
                memory.items[index].content = .sticker(sticker)
            case .sound(var clip):
                clip.fileName = own(clip.fileName, sound: true)
                memory.items[index].content = .sound(clip)
            case .text:
                break
            }
        }
        return Memory(title: memory.title, body: memory.body, createdAt: memory.createdAt,
                      memoryDate: memory.memoryDate, savedAt: rescue.saved ? .now : nil, items: memory.items,
                      backgroundFileName: own(memory.backgroundFileName, sound: false),
                      backgroundSummary: memory.backgroundSummary, paper: memory.paper,
                      pageColorName: memory.pageColorName, isDraft: !rescue.saved, hasBeenSaved: rescue.saved)
    }
}
