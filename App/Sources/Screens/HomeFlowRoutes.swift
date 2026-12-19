import Foundation
import MiraNoteKit

/// Home's navigation tokens, kept apart from HomeFlow's own file
/// (EditorFlowView.swift), which is near swiftlint's file length limit.
extension HomeFlow {
    /// Navigation token for the recently-deleted bin.
    struct TrashRoute: Hashable {}

    /// Navigation tokens for the Settings and Profile screens.
    enum AccountRoute: Hashable {
        case settings, appearance, language, profile, blocked
    }

    /// Navigation token for the star jar.
    struct StarJarRoute: Hashable {}

    /// What HomeFlow presents over Home (a full-screen cover).
    enum Route: Identifiable {
        case editor
        /// A blank page started from a journal's "+ New memory": filed there.
        case editorIn(journal: MemoryCollection.ID)
        /// A blank page started in a shared collection (ios #320): Save
        /// adds it there, made together if `together` (ios #340); leaving
        /// without Save keeps it as a journal draft.
        case editorInShared(collection: UUID, together: Bool)
        case editMemory(Memory)
        case chat
        /// A page Mira drafted in chat, opening in the editor as a new note;
        /// `prompts`: text on it filed only once rewritten (the trigger's question).
        case draft(Memory, prompts: [CanvasItem.ID: String] = [:], pushId: String? = nil)
        /// The photo trigger's story and ending, opened from a push.
        case trigger(TriggerOpening)

        var id: String {
            switch self {
            case .editor: return "editor"
            case .editorIn(let journal): return "editor-in-\(journal.uuidString)"
            case .editorInShared(let collection, _): return "editor-in-shared-\(collection.uuidString)"
            case .editMemory(let memory): return "edit-\(memory.id.uuidString)"
            case .chat: return "chat"
            case .draft(let memory, _, _): return "draft-\(memory.id.uuidString)"
            case .trigger(let opening): return "trigger-\(opening.pushId)"
            }
        }

        /// The journal a new page is filed in, when it was started in one.
        var journal: MemoryCollection.ID? {
            if case .editorIn(let id) = self { return id }
            return nil
        }

        /// The shared collection a new page is saved to, when started in one.
        var sharedCollection: UUID? {
            if case .editorInShared(let id, _) = self { return id }
            return nil
        }

        /// A new page started in a shared collection is made together.
        var sharedTogether: Bool {
            if case .editorInShared(_, let together) = self { return together }
            return false
        }
    }
}
