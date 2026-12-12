import Foundation

// Service protocols mirror the miranote-api POC surface so swapping the
// mocks for HTTP clients later does not touch view models (spec Q3).

/// Text transforms offered by the Text input sheet (sketch 2.1).
/// Backend mapping: text-clean-expand POC (:8001).
public enum TextTransformMode: String, CaseIterable, Identifiable, Sendable {
    case clean
    case expand
    case polish
    case shorten

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }
}

public protocol TextTransformService: Sendable {
    /// `text` transformed as `mode` says. With `around`, `text` is selected
    /// words and `around` the rest of their block (#238): the answer
    /// replaces only those words. Only Clean up takes selected words this
    /// way; the other modes refuse `around` (`SelectedWordsUnsupported`)
    /// before anything is sent, and Expand's are `expand(inserting:)`.
    func transform(_ text: String, mode: TextTransformMode, around: TextSurroundings?) async throws -> String
    /// `text` rewritten as the writer's own words ask (`/rewrite`, #205
    /// F6B: the chat box while writing). With `around`, `text` is selected
    /// words, as for `transform`.
    func rewrite(_ text: String, instruction: String, around: TextSurroundings?) async throws -> String
    /// Expand with words selected (#238 E3): one or two sentences about
    /// them at the insert point. Returns `added`, the exact characters the
    /// service inserted there, joint spaces and marks included.
    func expand(inserting insert: ExpandInsert) async throws -> String
}

public extension TextTransformService {
    /// The whole block, as before #238.
    func transform(_ text: String, mode: TextTransformMode) async throws -> String {
        try await transform(text, mode: mode, around: nil)
    }

    /// The whole block, as before #238.
    func rewrite(_ text: String, instruction: String) async throws -> String {
        try await rewrite(text, instruction: instruction, around: nil)
    }
}

/// Words longer than `/rewrite` takes (miranote-api #126: 3000 code
/// points), so they were not sent: the service would refuse them on every
/// try, and "try again" would never help. `selection`: they were selected
/// words (#238), which also go through this cap on Clean up.
public struct RewriteTooLong: Error, LocalizedError, Equatable {
    public let selection: Bool

    public init(selection: Bool = false) {
        self.selection = selection
    }

    public var errorDescription: String? {
        selection
            ? String(appCopy: "The selected words are too long for Mira to rewrite.")
            : String(appCopy: "This block is too long for Mira to rewrite.")
    }
}

/// Polish, Shorten and Expand asked with `around`: they take whole blocks
/// (#238 design Q2), and Expand's selected words go through
/// `expand(inserting:)`. Nothing was sent.
public struct SelectedWordsUnsupported: Error, Equatable {
    public let mode: TextTransformMode
}

extension String {
    /// The leading whole Characters whose code points come to at most
    /// `limit`, the way a Python service counts a string's length. Only a
    /// first Character longer than `limit` on its own is cut inside.
    func wholeCharacters(upTo limit: Int) -> String {
        var used = 0
        var end = startIndex
        for character in self {
            let size = character.unicodeScalars.count
            guard used + size <= limit else { break }
            used += size
            end = index(after: end)
        }
        if end == startIndex, !isEmpty {
            return String(String.UnicodeScalarView(unicodeScalars.prefix(limit)))
        }
        return String(self[..<end])
    }
}

/// Voice dictation entry (sketch 2.1 "voice", Home pill glyph).
/// Backend mapping: voice-to-text POC (:8005).
public protocol VoiceTranscriptionService: Sendable {
    func transcribe(audio: Data, filename: String) async throws -> String
    /// The same, with `history` -- the page's text just before where the
    /// words will land -- sent along as recognition context.
    func transcribe(audio: Data, filename: String, history: String?) async throws -> String
    /// Asks the writer's OK to send content before the work starts (#151),
    /// then for sign-in (#95): the consent wrapper (`ServiceContainer.asking`)
    /// shows the sheets when needed and throws `AIConsentError` for a Not
    /// now; any other service says yes.
    /// Dictation asks before the mic starts, not after the take.
    func askToSend() async throws
}

public extension VoiceTranscriptionService {
    func askToSend() async throws {}

    /// Services that take no context just transcribe.
    func transcribe(audio: Data, filename: String, history: String?) async throws -> String {
        try await transcribe(audio: audio, filename: filename)
    }
}

/// AI sticker generation (sketch 2.2, D2 entry one).
public protocol StickerGenerationService: Sendable {
    func generateSticker(prompt: String) async throws -> GeneratedSticker
}

/// Style transfer (sketch 2.2, D2 entry two).
public protocol StyleTransferService: Sendable {
    func apply(style: StickerStyle, to images: [ImageRef]) async throws -> [ImageRef]
}

// MARK: - Mocks (v1 ships these; see spec non-goals)

/// Selected words (#238) are answered distinctly: Clean up and Rewrite
/// prefix the selection, and Expand inserts " Added by Mira." with the
/// service's joints. Whole blocks are answered as before.
public struct MockTextTransformService: TextTransformService {
    public init() {}

    public func transform(_ text: String, mode: TextTransformMode, around: TextSurroundings?) async throws -> String {
        if around != nil, mode != .clean { throw SelectedWordsUnsupported(mode: mode) }
        try await Task.sleep(for: .milliseconds(300))
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if around != nil { return "(cleaned -- mock) " + trimmed }
        switch mode {
        case .clean:
            return trimmed
        case .expand:
            return trimmed + "\n\n(expanded draft -- mock)"
        case .polish:
            return "(polished -- mock) " + trimmed
        case .shorten:
            return "(shortened -- mock) " + trimmed
        }
    }

    /// The block, or the selected words, prefixed.
    public func rewrite(_ text: String, instruction: String, around: TextSurroundings?) async throws -> String {
        try await Task.sleep(for: .milliseconds(300))
        return "(rewritten -- mock) " + text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func expand(inserting insert: ExpandInsert) async throws -> String {
        try await Task.sleep(for: .milliseconds(300))
        return Self.added(after: insert.head, before: insert.tail)
    }

    /// " Added by Mira." at the insert point, with the service's joints: one
    /// space after a sentence end (none after a Chinese or Japanese one),
    /// its own line after a list or a line with no end mark, and one space
    /// before words that follow with none.
    static func added(after head: String, before tail: String) -> String {
        let sentence = "Added by Mira."
        let mark = head.last { !$0.isLatinCloser && !$0.isCJKCloser }
        let left = mark?.isCJKEndMark == true ? "" : mark?.isLatinEndMark == true ? " " : "\n"
        let next = tail.first
        let right = next == nil || next?.isWhitespace == true || next?.isCJK == true ? "" : " "
        return left + sentence + right
    }
}

public struct MockVoiceTranscriptionService: VoiceTranscriptionService {
    public init() {}

    public func transcribe(audio: Data, filename: String) async throws -> String {
        try await Task.sleep(for: .milliseconds(300))
        return "Transcribed voice note (mock)"
    }
}

public struct MockStickerGenerationService: StickerGenerationService {
    public init() {}

    public func generateSticker(prompt: String) async throws -> GeneratedSticker {
        try await Task.sleep(for: .milliseconds(300))
        return GeneratedSticker(prompt: prompt, symbolName: "sparkles")
    }
}

public struct MockStyleTransferService: StyleTransferService {
    public init() {}

    public func apply(style: StickerStyle, to images: [ImageRef]) async throws -> [ImageRef] {
        try await Task.sleep(for: .milliseconds(300))
        return images.map { image in
            ImageRef(displayName: image.displayName + " (" + style.displayName + ")")
        }
    }
}
