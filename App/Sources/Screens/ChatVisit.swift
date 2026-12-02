import MiraNoteKit
import SwiftUI

/// One Mira chat: its transcript, the pages found under it, and where it
/// was scrolled. Home keeps it while the user looks at a page the chat
/// opened, and lets it go when the user leaves for Home (#277); nothing
/// of it is saved.
@MainActor
@Observable
final class ChatVisit {
    let viewModel: ChatViewModel
    /// Mira answers "find" questions with pages, not paragraphs (v2.1):
    /// every user message also runs the library search; hits render as
    /// tappable covers under it.
    let findPages: (String) -> [PageHit]
    var hits: [ChatMessage.ID: [PageHit]] = [:]
    /// The message at the top of the transcript.
    var topMessage: ChatMessage.ID?
    /// The page each opened draft card made, by its message: the card
    /// opens that page again, not another.
    var draftPages: [ChatMessage.ID: Memory.ID] = [:]

    init(
        service: ChatService,
        transcription: VoiceTranscriptionService,
        studio: ImageStudioService,
        recorderFactory: @escaping @MainActor () -> AudioRecording,
        findPages: @escaping (String) -> [PageHit]
    ) {
        self.findPages = findPages
        // Each outgoing message carries the pages that match it, so the
        // companion answers from the user's own notes (journal mode).
        viewModel = ChatViewModel(
            service: service,
            studio: studio,
            transcription: transcription,
            makeRecorder: recorderFactory,
            imageStore: MiraChatView.photoStore,
            notesForMessage: { message in
                findPages(message).map { ChatNote(page: $0.memory) }
            }
        )
    }
}
