import Foundation

/// The per-user context sent with each `/transcribe` request. The server's
/// own limits (miranote-api `poc/voice-to-text/README.md`, "Per-user
/// context") are 500 hotwords and 100 correction pairs, each string 1-40
/// characters, the last 300 characters of history, and 16 KB for the
/// whole field, cut silently past that -- this type stays inside the
/// limits itself rather than relying on the server's cut.
public struct TranscriptionContext: Codable, Equatable, Sendable {
    public struct CorrectionField: Codable, Equatable, Sendable {
        public var from: String
        public var to: String
    }

    public static let maxHotwords = 500
    public static let maxCorrections = 100
    public static let maxHistory = 300
    public static let maxFieldBytes = 16 * 1024

    public var hotwords: [String]
    public var corrections: [CorrectionField]
    /// The page's text just before where the dictated words will land.
    /// Journal content: it only ever leaves the device inside the
    /// transcription request itself, which the server never stores.
    public var history: String?

    public init(hotwords: [String], corrections: [CorrectionField], history: String? = nil) {
        self.hotwords = hotwords
        self.corrections = corrections
        self.history = history
    }

    public var isEmpty: Bool { hotwords.isEmpty && corrections.isEmpty && (history ?? "").isEmpty }

    /// Hotwords (correction targets first, then the lexicon, most
    /// important first) plus the correction pairs, both already capped --
    /// nil when there is nothing worth sending. Duplicates are dropped
    /// only when exact, like the server: case variants ("sticker",
    /// "Sticker") are both kept, since dropping them measurably changed
    /// the server's retrieval (debug/stt-eval/step2/REPORT.md).
    public static func build(lexicon: [String], corrections: [CorrectionPair]) -> TranscriptionContext? {
        var seen = Set<String>()
        var hotwords: [String] = []
        for term in corrections.map(\.to) + lexicon where seen.insert(term).inserted {
            hotwords.append(term)
        }
        let context = TranscriptionContext(
            hotwords: Array(hotwords.prefix(maxHotwords)),
            corrections: corrections.prefix(maxCorrections).map { CorrectionField(from: $0.from, to: $0.to) }
        )
        return context.isEmpty ? nil : context
    }

    /// `context` with `history` (its last 300 characters) added; nil only
    /// when both are empty.
    public static func adding(history: String?, to context: TranscriptionContext?) -> TranscriptionContext? {
        let tail = history.map { String($0.suffix(maxHistory)) }
        var result = context ?? TranscriptionContext(hotwords: [], corrections: [])
        result.history = (tail ?? "").isEmpty ? nil : tail
        return result.isEmpty ? nil : result
    }

    /// The JSON string for the request's `context` multipart field, or nil
    /// when there is nothing to send. Over 16 KB, the least important
    /// hotwords (the tail) go first, then the oldest corrections (their
    /// tail): long pairs alone can pass the limit.
    public func multipartFieldValue() -> String? {
        guard !isEmpty else { return nil }
        var trimmed = self
        while let data = try? JSONEncoder().encode(trimmed) {
            if data.count <= Self.maxFieldBytes || (trimmed.hotwords.isEmpty && trimmed.corrections.isEmpty) {
                return String(data: data, encoding: .utf8)
            }
            if trimmed.hotwords.isEmpty {
                trimmed.corrections.removeLast(max(1, trimmed.corrections.count / 10))
            } else {
                trimmed.hotwords.removeLast(max(1, trimmed.hotwords.count / 10))
            }
        }
        return nil
    }
}
