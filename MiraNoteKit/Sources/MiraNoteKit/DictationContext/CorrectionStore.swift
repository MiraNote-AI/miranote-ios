import Foundation

/// A fix the user made by hand to a dictated word or phrase: `from` is what
/// the engine heard, `to` is what they meant.
public struct CorrectionPair: Codable, Equatable, Sendable {
    public var from: String
    public var to: String
    public var lastUsed: Date

    public init(from: String, to: String, lastUsed: Date) {
        self.from = from
        self.to = to
        self.lastUsed = lastUsed
    }
}

/// The on-device correction list: the most recent 100 fixes, deduplicated.
/// Persisted like `LexiconStore`, under the same Application Support
/// folder; never synced.
public struct CorrectionStore: Sendable {
    public static let capacity = 100

    private let file: URL

    public init(file: URL = CorrectionStore.defaultFile) {
        self.file = file
    }

    public static var defaultFile: URL {
        DictationContextPaths.root.appendingPathComponent("corrections.json")
    }

    public func load() -> [CorrectionPair] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        guard let pairs = try? JSONDecoder().decode([CorrectionPair].self, from: data) else {
            DictationContextPaths.setAside(file)
            return []
        }
        return pairs
    }

    public func save(_ pairs: [CorrectionPair]) throws {
        try DictationContextPaths.prepare(file.deletingLastPathComponent())
        try JSONEncoder().encode(pairs).write(to: file, options: .atomic)
    }

    /// Records `from -> to`, most recent first; an existing pair (matched
    /// case-insensitively on both sides) moves to the front with a fresh
    /// date instead of duplicating. Over `capacity`, the oldest drops.
    public static func recording(
        from: String, to: String, into pairs: [CorrectionPair], at now: Date = .now
    ) -> [CorrectionPair] {
        var kept = pairs.filter {
            !($0.from.lowercased() == from.lowercased() && $0.to.lowercased() == to.lowercased())
        }
        kept.insert(CorrectionPair(from: from, to: to, lastUsed: now), at: 0)
        return Array(kept.prefix(capacity))
    }

    /// The word or phrase replacement between a dictation's raw text and
    /// what the user edited it into: the words outside the common
    /// prefix/suffix. Nil for a pure insertion, a pure deletion, or a
    /// change longer than a phrase on either side -- not a correction,
    /// just an edit. Diffed word by word, not character by character, so a
    /// short replacement that happens to share a leading or trailing
    /// letter with its neighbor ("TJ" -> "Trader Joe's") still comes out
    /// whole instead of splitting on that letter.
    public static func diff(baseline: String, edited: String) -> (from: String, to: String)? {
        guard baseline != edited else { return nil }
        let old = wordTokens(baseline), new = wordTokens(edited)
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var oldEnd = old.count, newEnd = new.count
        while oldEnd > prefix, newEnd > prefix, old[oldEnd - 1] == new[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }
        let from = joinTokens(Array(old[prefix..<oldEnd]))
        let to = joinTokens(Array(new[prefix..<newEnd]))
        guard (1...40).contains(from.count), (1...40).contains(to.count) else { return nil }
        return (from, to)
    }

    /// Splits on whitespace, except each CJK character is its own token --
    /// Chinese puts no spaces between words, so a run of them would
    /// otherwise diff as one giant, unsplittable token.
    private static func wordTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in text {
            if character.isWhitespace {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else if isCJK(character) {
                if !current.isEmpty { tokens.append(current); current = "" }
                tokens.append(String(character))
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// The inverse of `wordTokens`: a space between two tokens, except
    /// between two CJK ones, which take none.
    private static func joinTokens(_ tokens: [String]) -> String {
        var result = ""
        for token in tokens {
            let tokenIsCJK = token.count == 1 && token.first.map(isCJK) == true
            if !result.isEmpty, !(result.last.map(isCJK) == true && tokenIsCJK) {
                result += " "
            }
            result += token
        }
        return result
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        switch scalar {
        case 0x3000...0x30FF, // CJK symbols and punctuation, hiragana, katakana
             0x3100...0x312F, // bopomofo
             0x31F0...0x31FF, // katakana extensions
             0x3400...0x4DBF, // CJK extension A
             0x4E00...0x9FFF, // CJK unified ideographs
             0xF900...0xFAFF, // CJK compatibility ideographs
             0xFF00...0xFFEF, // full- and half-width forms
             0x20000...0x3134F: // CJK extensions B to G
            return true
        default:
            return false
        }
    }
}
