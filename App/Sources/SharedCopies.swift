import MiraNoteKit
import SwiftUI

/// Journal pages copied into shared collections (ios #320, design.md 1.4
/// and 1.8): the copy is made here (the files off the main actor, the
/// snapshot with the export's renderer), then the engine queues it. The
/// original stays in the journal, which never learns of the copy.
@MainActor
enum SharedCopies {
    /// Why a copy was not queued, other than its size: no sharing (signed
    /// out), or the collection went (removed, deleted or left) meanwhile.
    enum Unqueued: Error { case noSharing, collectionGone }

    /// The copier for the signed-in writer; nil without sharing or signed out.
    static var copier: SharedPageCopier? {
        guard let engine = SharedCollections.engine, let me = SharedCollections.me else { return nil }
        return SharedPageCopier(images: ImageFileStore(), sounds: SoundFileStore(), media: engine.mediaDirectory,
                                me: me, limits: limits)
    }

    /// The quick look before the picker: is the page too big to share?
    static func check(_ memory: Memory) -> SharedCopyProblem? {
        copier?.check(memory)
    }

    /// Copies a saved journal page into a collection the writer can add
    /// to, or replaces its copy there (Update). It shows there at once and
    /// the outbox uploads it. Throws `SharedCopyProblem` before anything
    /// is queued when the page is over the server's limits, and `Unqueued`
    /// when it could not be queued.
    static func add(_ memory: Memory, to collectionID: UUID) async throws {
        try await copy(memory, to: collectionID, journalPage: true)
    }

    /// Save on a page started in a shared collection ("+", design.md 1.4):
    /// it goes there as the writer's own page, and the journal keeps
    /// nothing of it: once the copy is queued, its autosaved draft goes,
    /// and so do the files the editor wrote (copied into `Shared/media`).
    /// Until then the draft stays, so a crash mid-copy loses nothing.
    /// False when it is too big to share or there is no sharing: the
    /// caller files it in the journal instead. A copy that fails later
    /// (the collection went meanwhile) files it in the journal too.
    static func save(_ memory: Memory, startedIn collectionID: UUID, journal: HomeViewModel) -> Bool {
        guard let copier, copier.check(memory) == nil else { return false }
        Task {
            do {
                try await copy(memory, to: collectionID, journalPage: false)
                journal.unfile(memory.id)
                journal.forgetFiles(of: memory, images: ImageFileStore(), sounds: SoundFileStore(),
                                    favorites: .forCurrentProcess())
            } catch {
                journal.file(memory, inCollection: nil, orTitled: HomeFlow.inbox)
            }
        }
        return true
    }

    /// The copy, queued; with `journalPage`, recorded as the journal
    /// page's copy (and replacing its earlier copy there). Throws when it
    /// is not queued.
    private static func copy(_ memory: Memory, to collectionID: UUID, journalPage: Bool) async throws {
        guard let engine = SharedCollections.engine, let copier else { throw Unqueued.noSharing }
        let previous = journalPage
            ? engine.copies(of: memory.id).first { $0.collectionID == collectionID }.flatMap(engine.copyPage) : nil
        var copy = try await Task.detached(priority: .userInitiated) {
            try copier.copy(memory, replacing: previous)
        }.value
        try copier.addSnapshot(snapshot(of: copy.page.doc.memory), to: &copy, replacing: previous)
        guard engine.add(copy, of: journalPage ? memory : nil, to: collectionID) else {
            copier.discard(copy)
            throw Unqueued.collectionGone
        }
    }

    /// Update (design.md 1.8): every copy the original was saved after
    /// becomes a new version of the same page.
    static func update(_ memory: Memory) async throws {
        guard let engine = SharedCollections.engine else { return }
        for origin in engine.staleCopies(of: memory) {
            try await add(memory, to: origin.collectionID)
        }
    }

    /// The collections holding a copy of the journal page: "Lisbon and
    /// Porto", in the app's language. Empty without one.
    static func places(of memoryID: UUID) -> String {
        guard let engine = SharedCollections.engine else { return "" }
        let titles = engine.copies(of: memoryID).compactMap { engine.library.collection($0.collectionID)?.title }
        let list = ListFormatter()
        list.locale = AppSettings.shared.language.locale
        return list.string(from: titles) ?? titles.joined(separator: ", ")
    }

    /// What the writer is told when the copy cannot be made.
    static func text(_ error: Error) -> String {
        error is SharedCopyProblem
            ? String(appCopy: "This page is too big to share.")
            : String(appCopy: "Something went wrong. Try again.")
    }

    /// The 2x JPEG the export makes (`PageExporter`), drawn from the copy:
    /// its files are in `Shared/media`, where the renderer looks.
    private static func snapshot(of memory: Memory) -> Data? {
        PageExporter.render(memory, quality: .standard).flatMap { PageExporter.data(from: $0, format: .jpg) }
    }

    private static var limits: SharedLimits {
        #if DEBUG
        // -UITEST: `-SHARED-MAX-ELEMENTS <n>` makes a seeded page too big.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITEST"), let index = arguments.firstIndex(of: "-SHARED-MAX-ELEMENTS"),
           arguments.indices.contains(index + 1), let elements = Int(arguments[index + 1]) {
            var limits = SharedLimits.server
            limits.elements = elements
            return limits
        }
        #endif
        return .server
    }
}

/// A shared collection to open on Home's stack once nothing is presented
/// over it: where "Share to..." just added a page. `newPage`: the shared
/// collection whose "+" asks HomeFlow for the editor on a new page.
@MainActor
@Observable
final class SharedCollectionOpener {
    static let shared = SharedCollectionOpener()
    var pending: UUID?
    var newPage: UUID?
}

/// Opens `SharedCollectionOpener`'s collection when the sheet has gone,
/// and hands a "+" to HomeFlow's editor (`onNewPage`).
struct SharedCollectionOpening: ViewModifier {
    @Binding var path: NavigationPath
    let onNewPage: (UUID) -> Void
    @State private var opener = SharedCollectionOpener.shared

    func body(content: Content) -> some View {
        content
            .task(id: opener.pending) {
                guard let id = opener.pending, await RootPresentation.waitUntilBare(), opener.pending == id
                else { return }
                opener.pending = nil
                path.append(SharedCollectionRoute(id: id))
            }
            .onChange(of: opener.newPage) { _, id in
                guard let id else { return }
                opener.newPage = nil
                onNewPage(id)
            }
    }
}
