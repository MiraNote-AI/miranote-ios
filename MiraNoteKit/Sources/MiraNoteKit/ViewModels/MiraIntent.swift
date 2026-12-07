import CoreGraphics
import Foundation

struct MiraTimeoutError: Error {}

private extension TextTransformMode {
    var receiptLine: String {
        switch self {
        case .polish: return String(appCopy: "Polished the text.")
        case .expand: return String(appCopy: "Expanded the text.")
        case .clean: return String(appCopy: "Cleaned up the text.")
        case .shorten: return String(appCopy: "Shortened the text.")
        }
    }
}

/// A clarify-type failure raised during classification (e.g. "polish the
/// text" on a page with no text).
struct MiraClarifyError: Error {
    let question: String
    let chips: [String]
}

/// Where a picked image candidate lands.
public enum ImageChoicePlacement: Equatable, Sendable {
    case picture
    case sticker
    case background
}

/// What a successful turn produced. Mutations are described, not applied --
/// the coordinator applies them on the main actor after the await returns.
enum MiraOutcome: Sendable {
    case textChanged(CanvasItem.ID, String, MiraReceipt)
    case titleAdded(String, MiraReceipt)
    case textAdded(String, MiraReceipt)
    /// Handles ride along unresolved: the guards run on the main actor at
    /// settle time, against the page as it stands then, because `perform`
    /// runs off it and the page can move underneath.
    case pageEdited([ElementChange], handles: [String: CanvasItem.ID])
    /// Slow image work Mira asked for; the coordinator runs it as its own
    /// turn under the image budget.
    case backgroundRequested(BackgroundRequest, reply: String)
    /// Same, for a photo she chose to restyle after reading the page.
    case photoRestyleRequested(PhotoRestyleRequest, handles: [String: CanvasItem.ID])
    case reply(String, sessionID: String?)
    // Image and style families (applied in MiraCanvasCoordinator+Images).
    case imageChoices([Data], prompt: String, placement: ImageChoicePlacement)
    case imageReplaced(CanvasItem.ID, Data, MiraReceipt)
    case stickerReplaced(CanvasItem.ID, Data, prompt: String, MiraReceipt)
    /// Edit of an EXISTING sticker: label and symbol are read from the
    /// item at settle time, so only the pixels ride along.
    case stickerEdited(CanvasItem.ID, Data, MiraReceipt)
    case filterApplied(CanvasItem.ID, name: String, MiraReceipt)
    case frameApplied(CanvasItem.ID, name: String, MiraReceipt)
    case textResized(CanvasItem.ID, up: Bool, MiraReceipt)
    case textRecolored(CanvasItem.ID, colorName: String, MiraReceipt)
    case backgroundCleared(MiraReceipt)
}

/// V1 local intent rules. The structured page-draft backend (plan D3 gap)
/// will replace classification; the surrounding turn machinery stays.
enum MiraIntent {
    case transformText(CanvasItem.ID, original: String, TextTransformMode)
    /// AI-driven: the page rides along; the model reads it and titles it.
    case addTitle(pageNotes: [ChatNote])
    /// AI-driven: a few warm sentences about the page (its photo included).
    case addCaption(pageNotes: [ChatNote])
    /// Anything the keyword ladder does not catch. The page rides along
    /// as a map of numbered elements plus a rendering, and whatever Mira
    /// decides to do with it comes back as edits. This replaces both the
    /// old free-conversation fallback and the hardcoded local rearrange:
    /// with the page in front of her, "tidy this up" is a judgment, not a
    /// fixed single-column stack.
    case canvasTurn(String, PageContext, handles: [String: CanvasItem.ID])
    case clarifyNoText
    case clarifyNothingToArrange
    // Image and style families; their cues live in MiraIntent+Image.swift.
    case generateImage(prompt: String, sticker: Bool)
    case editPhoto(CanvasItem.ID, imageData: Data, instruction: String)
    case makeSticker(CanvasItem.ID, imageData: Data, prompt: String)
    case applyFilter(CanvasItem.ID, name: String)
    case applyFrame(CanvasItem.ID, name: String)
    case resizeText(CanvasItem.ID, up: Bool)
    case recolorText(CanvasItem.ID, colorName: String)
    case clarifyPhoto(question: String)
    case editSticker(CanvasItem.ID, imageData: Data, instruction: String, prompt: String)
    case clarifySticker(question: String)
    case setBackground(prompt: String)
    case clearBackground
    case illustrateText(prompt: String)

    /// Where classify reads photo bytes from; the coordinator points this
    /// at its own store, tests at a temp directory.
    @MainActor static var classifyImageStore = ImageFileStore()

    /// Asks that want WORDS on the page. ONE list, two consumers: the
    /// caption branch of classify, and the photo family's free-edit guard
    /// (a photo mention must never steal a caption wish). Escaped cues:
    /// peiwen, jia-yi-duan, xie-yi-duan, jia-duan-wenzi, xie-duan,
    /// miaoshu, xie-ji-ju.
    static let captionCues = [
        "caption", "add a few words", "add words", "add text", "add a text",
        "write something", "write a few", "describe",
        "\u{914D}\u{6587}", "\u{52A0}\u{4E00}\u{6BB5}", "\u{5199}\u{4E00}\u{6BB5}",
        "\u{52A0}\u{6BB5}\u{6587}\u{5B57}", "\u{5199}\u{6BB5}",
        "\u{63CF}\u{8FF0}", "\u{5199}\u{51E0}\u{53E5}"
    ]

    /// Selected text block first; else the longest non-empty block (the
    /// prose body -- titles and date captions are short).
    @MainActor
    static func targetTextBlock(editor: CanvasViewModel) -> (CanvasItem.ID, String)? {
        let candidates = editor.orderedItems.compactMap { item -> (CanvasItem.ID, String)? in
            guard case .text(let block) = item.content,
                  !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (item.id, block.text)
        }
        if let selected = editor.selectedItemID,
           let match = candidates.first(where: { $0.0 == selected }) {
            return match
        }
        return candidates.max { $0.1.count < $1.1.count }
    }

    /// Asks that want a title WRITTEN, as opposed to asks about the title
    /// that is already there. English only, because the branch it gates
    /// is: the title cue has always been the literal word "title", so a
    /// Chinese ask has never reached it and goes to the canvas turn.
    static func wantsANewTitle(_ lowered: String) -> Bool {
        let cues = ["add", "give", "write", "name", "come up with", "suggest", "need a"]
        return cues.contains { lowered.contains($0) }
    }

    /// Does `lowered` actually use one of these words?
    ///
    /// Plain `contains` is how the keyword ladder keeps mistaking a noun
    /// for a request -- and it bites inside words too: "remove the
    /// background" contains "move". Latin cues therefore match on word
    /// boundaries; CJK cues stay substrings, since Chinese has no spaces.
    static func usesAny(_ cues: [String], in lowered: String) -> Bool {
        let words = Set(
            lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        )
        for cue in cues {
            let isLatin = cue.allSatisfy { $0.isASCII }
            if !isLatin {
                if lowered.contains(cue) { return true }
            } else if cue.contains(" ") {
                if lowered.contains(cue) { return true }
            } else if words.contains(cue) {
                return true
            }
        }
        return false
    }

    /// The layout vocabulary. Shared by the nothing-to-arrange guard and
    /// the offline fallback so the two cannot drift apart.
    static func isLayoutAsk(_ words: String) -> Bool {
        let lowered = words.lowercased()
        return ["tidy", "layout", "organize", "arrange"].contains { lowered.contains($0) }
    }

    /// The page as Mira reads it, plus the handle table the app keeps.
    /// `render` is nil in tests and previews -- Mira then answers from
    /// the map alone, which is not a failure.
    @MainActor
    static func pageContext(
        editor: CanvasViewModel, render: (() -> Data?)?
    ) -> (PageContext, [String: CanvasItem.ID]) {
        let (map, handles) = PageMap.build(
            from: editor.composedMemory(),
            canvasWidth: MiraNoteConfig.pageWidth
        )
        return (PageContext(map: map, image: render?()), handles)
    }

    @MainActor
    static func classify(
        _ prompt: String, editor: CanvasViewModel, render: (() -> Data?)? = nil
    ) -> MiraIntent {
        let lowered = prompt.lowercased()

        func targetText() -> (CanvasItem.ID, String)? {
            Self.targetTextBlock(editor: editor)
        }

        // Image and style cues run first: photo-flavored wording ("make
        // the photo warmer") must win the filter, never fall into polish.
        if let imageIntent = Self.classifyImageOrStyle(
            lowered, prompt: prompt, editor: editor, imageStore: Self.classifyImageStore
        ) {
            return imageIntent
        }

        if lowered.contains("polish") || lowered.contains("warmer") || lowered.contains("softer") {
            if let (id, original) = targetText() {
                return .transformText(id, original: original, .polish)
            }
            return .clarifyNoText
        }
        if lowered.contains("expand") || lowered.contains("longer") {
            if let (id, original) = targetText() {
                return .transformText(id, original: original, .expand)
            }
            return .clarifyNoText
        }
        if lowered.contains("shorten") || lowered.contains("shorter") {
            if let (id, original) = targetText() {
                return .transformText(id, original: original, .shorten)
            }
            return .clarifyNoText
        }
        if lowered.contains("clean") || lowered.contains("tighten") {
            if let (id, original) = targetText() {
                return .transformText(id, original: original, .clean)
            }
            return .clarifyNoText
        }
        // "title" is a noun, not a request. Left bare it swallowed every
        // sentence ABOUT the title -- "move the title above the photo",
        // "the title is too small" -- and answered by writing a new one.
        // Only an add-shaped ask writes a title; the rest is Mira's job,
        // because she can see where the title actually is.
        if lowered.contains("title"), Self.wantsANewTitle(lowered) {
            return .addTitle(pageNotes: [ChatNote(page: editor.composedMemory())])
        }
        if Self.captionCues.contains(where: lowered.contains) {
            return .addCaption(pageNotes: [ChatNote(page: editor.composedMemory())])
        }
        // A page with nothing to arrange should say so rather than take a
        // receipt for a change that did nothing.
        if Self.isLayoutAsk(lowered), editor.items.count < 2 {
            return .clarifyNothingToArrange
        }
        let (context, handles) = Self.pageContext(editor: editor, render: render)
        return .canvasTurn(prompt, context, handles: handles)
    }

    var verb: String {
        switch self {
        case .transformText(_, _, .polish): return String(appCopy: "Polishing the text...")
        case .transformText(_, _, .expand): return String(appCopy: "Expanding the text...")
        case .transformText(_, _, .clean): return String(appCopy: "Cleaning up the text...")
        case .transformText(_, _, .shorten): return String(appCopy: "Shortening the text...")
        case .addTitle: return String(appCopy: "Adding a title...")
        case .addCaption: return String(appCopy: "Writing a few words...")
        case .canvasTurn(let words, _, _):
            return Self.isLayoutAsk(words)
                ? String(appCopy: "Tidying the layout...")
                : String(appCopy: "Working on the page...")
        case .clarifyNoText, .clarifyNothingToArrange: return String(appCopy: "Thinking...")
        case .generateImage: return String(appCopy: "Painting...")
        case .editPhoto: return String(appCopy: "Restyling the photo...")
        case .makeSticker: return String(appCopy: "Cutting the sticker...")
        case .editSticker: return String(appCopy: "Redrawing the sticker...")
        case .setBackground: return String(appCopy: "Painting the backdrop...")
        case .illustrateText: return String(appCopy: "Painting...")
        // Instant local work settles before the 400 ms delay ever shows it.
        case .applyFilter, .applyFrame, .resizeText, .recolorText, .clearBackground:
            return String(appCopy: "Working...")
        case .clarifyPhoto, .clarifySticker: return String(appCopy: "Thinking...")
        }
    }

    var affectedItems: Set<CanvasItem.ID> {
        switch self {
        case .transformText(let id, _, _),
             .editPhoto(let id, _, _),
             .makeSticker(let id, _, _),
             .applyFilter(let id, _),
             .applyFrame(let id, _),
             .resizeText(let id, _),
             .recolorText(let id, _),
             .editSticker(let id, _, _, _):
            return [id]
        default:
            return []
        }
    }

    func perform(
        text: TextTransformService,
        chat: ChatService,
        sessionID: String?,
        imageStudio: ImageStudioService
    ) async throws -> MiraOutcome {
        switch self {
        case .transformText(let id, let original, let mode):
            let transformed = try await text.transform(original, mode: mode)
            return .textChanged(id, transformed, MiraReceipt(
                changed: mode.receiptLine,
                kept: String(appCopy: "Layout, photos, and everything else stayed put.")
            ))
        case .addTitle(let pageNotes):
            return try await Self.performAddTitle(chat: chat, pageNotes: pageNotes)
        case .addCaption(let pageNotes):
            return try await Self.performAddCaption(chat: chat, pageNotes: pageNotes)
        case .canvasTurn(let prompt, let context, let handles):
            let reply = try await chat.reply(
                to: prompt, sessionID: sessionID, notes: [], page: context
            )
            return Self.outcome(of: reply, handles: handles)
        case .clarifyNoText:
            throw MiraClarifyError(
                question: String(appCopy: "There are no words on the page yet -- which text should I change?"),
                chips: ["Add a soft title"]
            )
        case .clarifyNothingToArrange:
            throw MiraClarifyError(
                question: String(appCopy: "There is not much on this page to arrange yet -- add a little first?"),
                chips: ["Add a soft title"]
            )
        case .generateImage, .editPhoto, .makeSticker, .applyFilter,
             .applyFrame, .resizeText, .recolorText, .clarifyPhoto,
             .editSticker, .clarifySticker, .setBackground, .clearBackground,
             .illustrateText:
            return try await performImageOrStyle(imageStudio: imageStudio)
        }
    }

    /// What Mira decided this turn. A reply can carry a drafted page, a
    /// request for slow image work, canvas edits, or just words -- one
    /// place to read them in priority order, so `perform` stays a router.
    private static func outcome(
        of reply: ChatReply, handles: [String: CanvasItem.ID]
    ) -> MiraOutcome {
        if let landed = MiraIntent.landedDraft(from: reply) {
            return landed
        }
        if let background = reply.backgroundRequest {
            return .backgroundRequested(background, reply: reply.text)
        }
        if let restyle = reply.photoRestyle {
            return .photoRestyleRequested(restyle, handles: handles)
        }
        if !reply.pageEdits.isEmpty {
            return .pageEdited(reply.pageEdits, handles: handles)
        }
        return .reply(reply.text, sessionID: reply.sessionID)
    }

    private static func performAddTitle(chat: ChatService, pageNotes: [ChatNote]) async throws -> MiraOutcome {
        let reply = try await chat.reply(
            to: "Give this page a short, soft title: five words or fewer, "
                + "warm and concrete. Answer with the title only.",
            sessionID: nil,
            notes: pageNotes
        )
        let title = MiraIntent.cleanTitle(reply.text)
        return .titleAdded(title.isEmpty ? String(appCopy: "A quiet moment") : title, MiraReceipt(
            changed: String(appCopy: "Added a soft title."),
            kept: String(appCopy: "Your words and photos are unchanged.")
        ))
    }

    private static func performAddCaption(chat: ChatService, pageNotes: [ChatNote]) async throws -> MiraOutcome {
        let reply = try await chat.reply(
            to: "Write one or two warm sentences for this page -- about "
                + "its photo if it has one. Answer with the sentences only, "
                + "in the language the page is written in. No commentary, "
                + "no markdown, no emoji.",
            sessionID: nil,
            notes: pageNotes
        )
        let words = MiraIntent.cleanPlacedText(reply.text)
        guard !words.isEmpty else {
            throw MiraClarifyError(
                question: String(appCopy: "I could not find words for this page -- try again?"),
                chips: ["Try again"]
            )
        }
        return .textAdded(words, MiraReceipt(
            changed: String(appCopy: "Added a few words."),
            kept: String(appCopy: "Everything else stayed put.")
        ))
    }

}

extension MiraIntent {
    /// `perform`, sent again once in a new session when the server forgot
    /// `sessionID` (idle TTL or a restart, #289), after `forget` drops it.
    /// Only a canvas turn sends the session: no other work runs twice.
    func performRenewingSession(
        text: TextTransformService, chat: ChatService,
        sessionID: String?, imageStudio: ImageStudioService,
        forget: @Sendable () async -> Void
    ) async throws -> MiraOutcome {
        do {
            return try await perform(text: text, chat: chat, sessionID: sessionID, imageStudio: imageStudio)
        } catch let error as BackendError where sessionID != nil && error.isUnknownSession {
            guard case .canvasTurn = self else { throw error }
            await forget()
            return try await perform(text: text, chat: chat, sessionID: nil, imageStudio: imageStudio)
        }
    }
}
