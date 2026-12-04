import Foundation

/// Where a dictation's words land in a field: at the caret, spaced from
/// the words around them (none between Chinese or Japanese characters),
/// for the user to edit before sending. Every Mira composer (the Home
/// chat, the canvas chat, the writing box's block) puts them in this way.
public enum DictatedWords {
    /// `words` (trimmed) put into `text` at `caret`, a UTF-16 offset; with
    /// no caret, or one past the end, after the last word. Returns the new
    /// text and the caret just after the words, or nil when there were no
    /// words.
    public static func insert(_ words: String, into text: String, at caret: Int?) -> (text: String, caret: Int)? {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        // A field of only spaces is an empty one.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (words, words.utf16.count) }
        let offset = min(max(caret ?? text.utf16.count, 0), text.utf16.count)
        // A caret inside a composed character (an emoji) lands after it.
        var index = text.startIndex
        while index < text.endIndex, text.utf16.distance(from: text.startIndex, to: index) < offset {
            index = text.index(after: index)
        }
        let before = text[..<index], after = text[index...]
        let leading = before.last.map { $0.isWhitespace || runTogether($0, words.first) } ?? true ? "" : " "
        let trailing = after.first.map { $0.isWhitespace || $0.isPunctuation || runTogether(words.last, $0) }
            ?? true ? "" : " "
        let inserted = leading + words + trailing
        let caretAfter = before.utf16.count + (leading + words).utf16.count
        return (String(before) + inserted + String(after), caretAfter)
    }

    /// Chinese and Japanese put no space between words: none between two
    /// of their characters (their full-width punctuation included).
    private static func runTogether(_ left: Character?, _ right: Character?) -> Bool {
        guard let left, let right else { return false }
        return isCJK(left) && isCJK(right)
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
