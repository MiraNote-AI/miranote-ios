import Foundation
import NaturalLanguage

/// Pulls the terms worth remembering out of a page's text: named people,
/// places and organizations (`NLTagger`, works across Chinese and English),
/// plus Latin-script words and phrases sitting inside non-Latin text -- the
/// code-switch brand names and English words a Chinese journal mixes in.
/// Pure and synchronous; ranking and storage are `LexiconStore`'s job.
public enum LexiconBuilder {
    private static let stopwords: Set<String> = [
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "being",
        "and", "or", "but", "if", "of", "in", "on", "at", "to", "for", "with",
        "it", "its", "this", "that", "these", "those", "i", "you", "he",
        "she", "we", "they", "my", "your", "his", "her", "our", "their",
        "do", "does", "did", "not", "no", "so", "as", "up", "down", "out",
        "about", "into", "over", "after", "before", "just", "then", "than"
    ]

    /// Entities and Latin phrases in `text`, each 1-40 characters, deduped
    /// case-insensitively, in the order they first appear.
    public static func extractTerms(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var seen = Set<String>()
        var terms: [String] = []
        func add(_ term: String) {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...40).contains(trimmed.count) else { return }
            guard !stopwords.contains(trimmed.lowercased()) else { return }
            let key = trimmed.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            terms.append(trimmed)
        }

        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex,
            unit: .word,
            scheme: .nameType,
            options: [.omitWhitespace, .joinNames]
        ) { tag, range in
            if let tag, [.personalName, .placeName, .organizationName].contains(tag) {
                add(String(text[range]))
            }
            return true
        }

        // Only worth looking for Latin code-switch phrases when the text
        // actually mixes scripts; over plain English prose this would just
        // join the whole sentence into one "phrase" (every word is Latin).
        if text.contains(where: isCJK) {
            for phrase in latinPhrases(in: text) { add(phrase) }
        }
        return terms
    }

    /// Runs of Latin-script word tokens joined by nothing but a space (so
    /// "Trader Joe's" lands as one phrase); a Chinese character, other
    /// punctuation, or a stopword in between breaks the run -- "on the way
    /// to Trader Joe's" must still yield "Trader Joe's", not the whole
    /// clause.
    private static func latinPhrases(in text: String) -> [String] {
        var phrases: [String] = []
        var current = ""
        var previousEnd: String.Index?
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range])
            let adjacent = previousEnd.map { text[$0..<range.lowerBound].allSatisfy { $0 == " " } } ?? false
            if isLatin(token), !stopwords.contains(token.lowercased()) {
                if !current.isEmpty, adjacent {
                    current += " " + token
                } else {
                    if !current.isEmpty { phrases.append(current) }
                    current = token
                }
            } else {
                if !current.isEmpty { phrases.append(current) }
                current = ""
            }
            previousEnd = range.upperBound
            return true
        }
        if !current.isEmpty { phrases.append(current) }
        return phrases
    }

    /// ASCII letters plus the apostrophe a possessive needs ("Joe's");
    /// good enough for the brand names and English words this is after.
    private static func isLatin(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        return token.unicodeScalars.allSatisfy { scalar in
            (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value) || scalar.value == 0x27
        }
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
