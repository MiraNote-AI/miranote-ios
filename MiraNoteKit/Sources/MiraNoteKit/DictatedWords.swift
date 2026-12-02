import Foundation

/// Where a dictation's words land in a field: at the caret, spaced from
/// the words around them, for the user to edit before sending. Every Mira
/// composer (the Home chat, the canvas chat, the writing box's block) puts
/// them in this way.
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
        let leading = before.isEmpty || before.last?.isWhitespace == true ? "" : " "
        let trailing = after.first.map { $0.isWhitespace || $0.isPunctuation } ?? true ? "" : " "
        let inserted = leading + words + trailing
        let caretAfter = before.utf16.count + (leading + words).utf16.count
        return (String(before) + inserted + String(after), caretAfter)
    }
}
