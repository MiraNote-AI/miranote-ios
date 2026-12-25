import Foundation
import Observation
import os

/// Home screen: the user's note collections, loaded from and persisted to a
/// `CollectionStore`.
@MainActor
@Observable
public final class HomeViewModel {
    public private(set) var library: MemoryLibrary
    private let store: CollectionStore

    public var collections: [MemoryCollection] { library.collections }
    public var trash: [TrashedMemory] { library.trash }

    /// Pages this model's load took out of the bin for good, until
    /// `forgetPurgedMedia` deletes their files.
    @ObservationIgnored private var purgedOnLoad: [TrashedMemory] = []
    private static let log = Logger(subsystem: "ai.miranote.app", category: "Bin")

    /// App entry point: load (and seed on first run) from a store; pages
    /// past their 30 days in the bin are purged on the way in.
    public init(store: CollectionStore, now: Date = .now) {
        self.store = store
        var loaded = store.load()
        let cutoff = now.addingTimeInterval(-30 * 24 * 3600)
        purgedOnLoad = loaded.trash.filter { $0.deletedAt <= cutoff }
        if !purgedOnLoad.isEmpty {
            loaded.trash.removeAll { $0.deletedAt <= cutoff }
            store.save(loaded)
        }
        self.library = loaded
    }

    /// Deletes the photos and sounds of the pages this model's load purged
    /// (#219), once. A file a kept page or a favorite still shows stays.
    /// Not in `init`: SwiftUI can build a model and drop it, and that one
    /// must not delete a page the live model's Bin still shows.
    /// If the favorites cannot be read, any file may be one: nothing is
    /// deleted, and the pages go back in the bin for the next launch.
    public func forgetPurgedMedia(images: ImageFileStore, sounds: SoundFileStore, favorites: StickerFavoritesStore) {
        guard !purgedOnLoad.isEmpty else { return }
        let pending = purgedOnLoad
        purgedOnLoad = []
        let favoriteStickers: [GeneratedSticker]
        do {
            favoriteStickers = try favorites.load()
        } catch {
            Self.log.error("Favorites unreadable, purged pages' media kept until next launch: \(error)")
            library.trash += pending
            store.save(library)
            return
        }
        forget(pending.map(\.memory), images: images, sounds: sounds, favorites: favoriteStickers)
    }

    /// A page saved to a shared collection instead of the journal (ios
    /// #320, a page started there): the files the editor wrote for it,
    /// copied into `Shared/media`, leave the journal's folders unless a
    /// page on the shelf or in the bin, or a favorite, names them. If the
    /// favorites cannot be read, any file may be one: nothing is deleted.
    /// Also a shared page's draft its delete took (ios #350), `keeping`
    /// the names the shared store still uses.
    public func forgetFiles(of memory: Memory, images: ImageFileStore, sounds: SoundFileStore,
                            favorites: StickerFavoritesStore, keeping: Set<String> = []) {
        guard let favoriteStickers = try? favorites.load() else { return }
        forget([memory], images: images, sounds: sounds, favorites: favoriteStickers, keeping: keeping)
    }

    /// Deletes the pages' files that no kept page or favorite names, nor
    /// `keeping`.
    private func forget(_ pages: [Memory], images: ImageFileStore, sounds: SoundFileStore,
                        favorites: [GeneratedSticker], keeping: Set<String> = []) {
        let kept = library.collections.flatMap(\.memories) + library.trash.map(\.memory)
        let keptImages = Set(kept.flatMap(\.imageFileNames) + favorites.map(\.fileName)).union(keeping)
        let keptSounds = Set(kept.flatMap(\.soundFileNames)).union(keeping)
        for name in Set(pages.flatMap(\.imageFileNames)).subtracting(keptImages) {
            images.delete(fileName: name)
        }
        for name in Set(pages.flatMap(\.soundFileNames)).subtracting(keptSounds) {
            sounds.delete(fileName: name)
        }
    }

    /// Test/preview entry point: start from a fixed in-memory list.
    public convenience init(collections: [MemoryCollection] = []) {
        self.init(store: InMemoryCollectionStore(collections: collections))
    }

    /// D3: Home shows an empty-state hint instead of onboarding.
    public var showsEmptyStateHint: Bool { collections.isEmpty }

    /// "Start a memory" -> a fresh canvas-ready Memory.
    public func startMemory() -> Memory { Memory(createdAt: .now, pageColorName: Memory.newPageColor) }

    /// The current version of a collection by id (so a pushed detail view can
    /// re-read after an edit).
    public func collection(_ id: MemoryCollection.ID) -> MemoryCollection? {
        collections.first { $0.id == id }
    }

    /// Create a new, empty collection and persist.
    public func addCollection(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        library.collections.append(MemoryCollection(title: trimmed))
        store.save(library)
    }

    /// A single note, looked up within a collection.
    public func note(_ noteID: Memory.ID, in collectionID: MemoryCollection.ID) -> Memory? {
        collections.first { $0.id == collectionID }?.memories.first { $0.id == noteID }
    }

    /// Update a note's title and body in place and persist.
    public func updateNote(
        _ noteID: Memory.ID,
        in collectionID: MemoryCollection.ID,
        title: String,
        body: String
    ) {
        guard
            let collectionIndex = library.collections.firstIndex(where: { $0.id == collectionID }),
            let noteIndex = library.collections[collectionIndex].memories
                .firstIndex(where: { $0.id == noteID })
        else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titled = name.isEmpty ? String(appCopy: "Untitled") : name
        library.collections[collectionIndex].memories[noteIndex].title = titled
        library.collections[collectionIndex].memories[noteIndex].body = body
        library.collections[collectionIndex].memories[noteIndex].savedAt = .now
        store.save(library)
        noteSavedText(library.collections[collectionIndex].memories[noteIndex])
    }

    /// Filing a saved memory under a collection, creating it on first use.
    /// Saving the same memory again replaces its earlier copy in place, so
    /// repeated taps on Save never duplicate. Persists afterwards.
    public func file(_ memory: Memory, underCollectionTitled title: String) {
        for index in library.collections.indices {
            if let existing = library.collections[index].memories
                .firstIndex(where: { $0.id == memory.id }) {
                let shelved = library.collections[index].memories[existing]
                var memory = memory
                // Opened and left without a change: still saved when it
                // was, so the star jar drops in only pages that changed.
                var unchanged = memory
                unchanged.savedAt = shelved.savedAt
                if unchanged == shelved { memory.savedAt = shelved.savedAt }
                library.collections[index].memories[existing] = memory
                store.save(library)
                noteSavedText(memory)
                return
            }
        }
        if let index = library.collections.firstIndex(where: { $0.title == title }) {
            library.collections[index].memories.append(memory)
        } else {
            library.collections.append(MemoryCollection(title: title, memories: [memory]))
        }
        store.save(library)
        noteSavedText(memory)
    }

    /// A page started in a journal ("+ New memory") goes to that journal by
    /// id: names are not unique. No journal, or one that is gone, files it
    /// under `title`. Filed already (autosave): replaced in place.
    public func file(_ memory: Memory, inCollection collectionID: MemoryCollection.ID?, orTitled title: String) {
        let filed = library.collections.contains { $0.memories.contains { $0.id == memory.id } }
        guard !filed, let index = library.collections.firstIndex(where: { $0.id == collectionID }) else {
            file(memory, underCollectionTitled: title)
            return
        }
        library.collections[index].memories.append(memory)
        store.save(library)
        noteSavedText(memory)
    }

    /// Feeds the page's own text to the on-device dictation lexicon
    /// (debounced, off the main thread inside the store) so later
    /// transcriptions can bias toward the names and words this writer
    /// actually uses. Local only -- the journal text itself never leaves
    /// the device.
    private func noteSavedText(_ memory: Memory) {
        let text = memory.lexiconText
        Task { await DictationContextStore.shared.rebuildLexicon(fromPageText: text) }
    }

    /// Takes a page off the shelf, not to the bin: one only the background
    /// autosave filed, whose canvas was then left blank (#282). Nothing the
    /// writer chose to keep: a page once saved (a star) stays, should Save
    /// have filed it while the editor was still up (its fold being cut).
    public func unfile(_ noteID: Memory.ID) {
        for index in library.collections.indices {
            library.collections[index].memories.removeAll { $0.id == noteID && $0.isDraft && !$0.hasBeenSaved }
        }
        store.save(library)
    }

    /// The page's "about" date is user-editable (v2.1): backfilled pages
    /// land in the month they are about, not the month they were made.
    public func setMemoryDate(
        _ noteID: Memory.ID,
        in collectionID: MemoryCollection.ID,
        to date: Date
    ) {
        guard
            let collectionIndex = library.collections.firstIndex(where: { $0.id == collectionID }),
            let noteIndex = library.collections[collectionIndex].memories
                .firstIndex(where: { $0.id == noteID })
        else { return }
        library.collections[collectionIndex].memories[noteIndex].memoryDate = date
        store.save(library)
    }

    /// A page on the shelf by id, wherever it is filed.
    public func memory(_ noteID: Memory.ID) -> Memory? {
        for collection in collections {
            if let memory = collection.memories.first(where: { $0.id == noteID }) { return memory }
        }
        return nil
    }

    // MARK: Recently deleted (30-day bin) and moving

    /// Deleting a page moves it to the bin -- never straight to oblivion.
    public func deleteNote(_ noteID: Memory.ID, from collectionID: MemoryCollection.ID) {
        guard
            let collectionIndex = library.collections.firstIndex(where: { $0.id == collectionID }),
            let noteIndex = library.collections[collectionIndex].memories
                .firstIndex(where: { $0.id == noteID })
        else { return }
        let removed = library.collections[collectionIndex].memories.remove(at: noteIndex)
        library.trash.insert(TrashedMemory(
            memory: removed,
            collectionTitle: library.collections[collectionIndex].title
        ), at: 0)
        store.save(library)
    }

    /// Puts a binned page back into its old collection (recreating it by
    /// title when it no longer exists).
    public func restore(_ trashedID: Memory.ID) {
        guard let index = library.trash.firstIndex(where: { $0.id == trashedID }) else { return }
        let entry = library.trash.remove(at: index)
        if let target = library.collections.firstIndex(where: { $0.title == entry.collectionTitle }) {
            library.collections[target].memories.append(entry.memory)
        } else {
            library.collections.append(
                MemoryCollection(title: entry.collectionTitle, memories: [entry.memory])
            )
        }
        store.save(library)
    }

    /// Long-press "Move to...": one page, one home (v2.1 one-journal rule).
    public func move(
        _ noteID: Memory.ID,
        from sourceID: MemoryCollection.ID,
        to destinationID: MemoryCollection.ID
    ) {
        guard sourceID != destinationID,
              let sourceIndex = library.collections.firstIndex(where: { $0.id == sourceID }),
              let destinationIndex = library.collections.firstIndex(where: { $0.id == destinationID }),
              let noteIndex = library.collections[sourceIndex].memories
                .firstIndex(where: { $0.id == noteID })
        else { return }
        let moved = library.collections[sourceIndex].memories.remove(at: noteIndex)
        library.collections[destinationIndex].memories.append(moved)
        store.save(library)
    }
}

// Internal: the shared store names a shared page's files the same way.
extension Memory {
    /// The page's files in the ImageFileStore: photos, stickers, backdrop.
    var imageFileNames: [String] {
        let placed = items.compactMap { item -> String? in
            switch item.content {
            case .image(let ref): return ref.fileName
            case .sticker(let sticker): return sticker.fileName
            case .text, .sound: return nil
            }
        }
        return (placed + [backgroundFileName]).filter { !$0.isEmpty }
    }

    /// The page's clips in the SoundFileStore.
    var soundFileNames: [String] {
        items.compactMap { item -> String? in
            guard case .sound(let clip) = item.content, !clip.fileName.isEmpty else { return nil }
            return clip.fileName
        }
    }
}

private extension Memory {
    /// Everything worth scanning for the dictation lexicon: title, body,
    /// and every text block's words.
    var lexiconText: String {
        let blocks = items.compactMap { item -> String? in
            guard case .text(let block) = item.content else { return nil }
            return block.text
        }
        return ([title, body] + blocks).joined(separator: "\n")
    }
}
