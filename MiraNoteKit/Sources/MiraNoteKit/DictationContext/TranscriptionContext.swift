import Foundation

/// The per-user context sent with each `/transcribe` request. The server's
/// own limits (miranote-api `poc/voice-to-text/README.md`, "Per-user
/// context") are 200 hotwords and 100 correction pairs, each string 1-40
/// characters, cut silently past that -- this type stays inside the limits
/// itself rather than relying on the server's cut.
public struct TranscriptionContext: Codable, Equatable, Sendable {
    public struct CorrectionField: Codable, Equatable, Sendable {
        public var from: String
        public var to: String
    }

    public var hotwords: [String]
    public var corrections: [CorrectionField]

    public var isEmpty: Bool { hotwords.isEmpty && corrections.isEmpty }

    /// Hotwords (correction targets first, then the lexicon, most
    /// important first) plus the correction pairs, both already capped --
    /// nil when there is nothing worth sending.
    public static func build(lexicon: [String], corrections: [CorrectionPair]) -> TranscriptionContext? {
        var seen = Set<String>()
        var hotwords: [String] = []
        func add(_ term: String) {
            let key = term.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            hotwords.append(term)
        }
        for pair in corrections { add(pair.to) }
        for term in lexicon { add(term) }

        let context = TranscriptionContext(
            hotwords: Array(hotwords.prefix(200)),
            corrections: corrections.prefix(100).map { CorrectionField(from: $0.from, to: $0.to) }
        )
        return context.isEmpty ? nil : context
    }

    /// The JSON string for the request's `context` multipart field, or nil
    /// when there is nothing to send.
    public func multipartFieldValue() -> String? {
        guard !isEmpty, let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
