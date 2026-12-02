import Foundation

/// Where Expand's sentences go with words selected (#238, E3): the insert
/// point, the end of the sentence in which the selection ends, so a
/// sentence is never split. The app computes it and sends the split; the
/// server trusts it (api `/expand` insert mode). Its tests are the
/// contract: a change to the rule is a change here plus a test row.
public enum ExpandSplit: Equatable, Sendable {
    /// Today's Expand on the whole block: no words selected, the whole
    /// block selected, or only whitespace after the insert point (the
    /// selection is in the last sentence, or reaches the block's end).
    case wholeBlock
    /// Insert mode. `before + selected + after` is the block, in full;
    /// `untilInsert` is the start of `after` up to the insert point, empty
    /// when the selection ends a sentence; `at` is the insert point in the
    /// block, in UTF-16 units.
    case insert(before: String, selected: String, untilInsert: String, after: String, at: Int)

    /// What Expand's insert mode sends for this split; nil for the whole
    /// block.
    public var request: ExpandInsert? {
        guard case let .insert(before, selected, untilInsert, after, _) = self else { return nil }
        return ExpandInsert(before: before, text: selected, untilInsert: untilInsert, after: after)
    }

    /// The block with `added` (the service's answer) at the insert point,
    /// built from the full words, and where the added words sit in it
    /// (UTF-16) without the joint's whitespace, for selecting them. Nil for
    /// the whole block.
    public func splice(_ added: String) -> (text: String, range: NSRange)? {
        guard case let .insert(before, selected, untilInsert, after, _) = self else { return nil }
        let head = before + selected + untilInsert
        let tail = after.droppingScalars(of: untilInsert)
        let words = added.trimmedOfWhitespace
        let lead = added.prefix { $0.isWhitespace }
        let location = head.utf16.count + (words.isEmpty ? added.utf16.count : lead.utf16.count)
        return (head + added + tail, NSRange(location: location, length: words.utf16.count))
    }
}

/// Expand's insert mode request (`POST /expand {text, before, after,
/// until_insert}`), as sent: `before` and `after` cut to the service's
/// 4000 code points on their far sides, as `TextSurroundings` cuts them.
/// `untilInsert` stays whole at the start of `after`.
public struct ExpandInsert: Equatable, Sendable {
    /// The end of the block before the selected words.
    public let before: String
    /// The selected words.
    public let text: String
    /// The words between the selection and the insert point: a prefix of
    /// `after`, empty when the selection ends a sentence.
    public let untilInsert: String
    /// The start of the block after the selected words.
    public let after: String

    public init(before: String, text: String, untilInsert: String, after: String) {
        let around = TextSurroundings(before: before, after: after)
        self.before = around.before
        self.text = text
        self.untilInsert = untilInsert
        self.after = around.after
    }

    /// The block up to the insert point, as sent.
    public var head: String { before + text + untilInsert }

    /// The block after the insert point, as sent.
    public var tail: String { after.droppingScalars(of: untilInsert) }
}

public enum ExpandInsertPoint {
    /// The split for `selection` (UTF-16) in `block`. The selection is
    /// trimmed and widened as `TextSelectionScope` does; only its end
    /// matters.
    public static func split(block: String, selection: NSRange, composing: Bool = false) -> ExpandSplit {
        split(TextSelectionScope(block: block, selection: selection, composing: composing))
    }

    /// The split for selected words; the whole block for none.
    public static func split(_ scope: TextSelectionScope?) -> ExpandSplit {
        guard let scope, !scope.isWholeBlock else { return .wholeBlock }
        let block = scope.before + scope.selected + scope.after
        let end = String.Index(utf16Offset: NSMaxRange(scope.range), in: block)
        let point = insertPoint(in: block, selectionEnd: end)
        let untilInsert = String(block[end..<point])
        // Only whitespace after the insert point is today's Expand. Words
        // the service cannot take before the insert point (a sentence past
        // its 4000 code points) cannot be sent in insert mode either.
        guard !block[point...].allSatisfy(\.isWhitespace),
              untilInsert.unicodeScalars.count <= TextSurroundings.sideLimit else { return .wholeBlock }
        return .insert(before: scope.before, selected: scope.selected, untilInsert: untilInsert,
                       after: scope.after, at: point.utf16Offset(in: block))
    }

    /// Where Expand's sentences go for a selection ending at `end`, its
    /// trailing whitespace already trimmed (design.md Q2):
    /// 1. in a list item, the end of the list;
    /// 2. a selection that ends a sentence, right after that sentence;
    /// 3. else the first line break (just before it) or sentence end after
    ///    the selection, or the block's end.
    static func insertPoint(in text: String, selectionEnd end: String.Index) -> String.Index {
        if let listEnd = endOfList(in: text, at: end) { return listEnd }
        if let closed = endOfSentence(in: text, closedAt: end) { return closed }
        var index = end
        while index < text.endIndex {
            if text[index].isNewline { return index }
            guard text[index].isEndMark else {
                index = text.index(after: index)
                continue
            }
            if let sentenceEnd = sentenceEnd(in: text, at: index) { return sentenceEnd }
            // Skip the rest of the run, so "..." is judged once.
            while index < text.endIndex, text[index].isEndMark { index = text.index(after: index) }
        }
        return text.endIndex
    }

    // MARK: Lists

    /// A list item: a bullet (- * + or a bullet or middle dot) or a number
    /// (1. 1) or one with the Chinese enumeration comma) before its text,
    /// as the api's `_LIST_ITEM`.
    private static let listItem = try? NSRegularExpression(
        pattern: "^[ \\t]*(?:[-*+\\u2022\\u00B7]|\\d{1,3}[.)\\u3001])[ \\t]+\\S"
    )

    /// For a selection ending in a list item, the end of its last
    /// consecutive item line: prose never goes between list items.
    private static func endOfList(in text: String, at end: String.Index) -> String.Index? {
        let closesLine = end == text.endIndex || text[end].isNewline
        let probe = end > text.startIndex && closesLine ? text.index(before: end) : end
        let line = lineRange(in: text, containing: probe)
        guard isListItem(text[line]) else { return nil }
        var listEnd = line.upperBound
        while listEnd < text.endIndex {
            let next = lineRange(in: text, containing: text.index(after: listEnd))
            guard !next.isEmpty, isListItem(text[next]) else { break }
            listEnd = next.upperBound
        }
        return listEnd
    }

    private static func lineRange(in text: String, containing index: String.Index) -> Range<String.Index> {
        var start = index
        while start > text.startIndex, !text[text.index(before: start)].isNewline {
            start = text.index(before: start)
        }
        var end = index
        while end < text.endIndex, !text[end].isNewline { end = text.index(after: end) }
        return start..<end
    }

    private static func isListItem(_ line: Substring) -> Bool {
        let line = String(line)
        return listItem?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    // MARK: Sentence ends

    /// For a selection that ends with an end mark (perhaps before closers
    /// it took or left), the end of that sentence; nil when the mark ends
    /// no sentence ("Dr.", "3.").
    private static func endOfSentence(in text: String, closedAt end: String.Index) -> String.Index? {
        guard end > text.startIndex else { return nil }
        var mark = text.index(before: end)
        while mark > text.startIndex, text[mark].isLatinCloser || text[mark].isCJKCloser {
            mark = text.index(before: mark)
        }
        guard text[mark].isEndMark else { return nil }
        var runStart = mark
        while runStart > text.startIndex, text[text.index(before: runStart)].isEndMark {
            runStart = text.index(before: runStart)
        }
        guard let sentenceEnd = sentenceEnd(in: text, at: runStart), sentenceEnd >= end else { return nil }
        return sentenceEnd
    }

    /// If a sentence ends with the run of end marks starting at `index`,
    /// the index just past it: its marks, its closers and any emoji right
    /// after. Nil when the run ends no sentence.
    static func sentenceEnd(in text: String, at index: String.Index) -> String.Index? {
        if text[index].isCJKEndMark { return cjkSentenceEnd(in: text, at: index) }
        if text[index].isLatinEndMark { return latinSentenceEnd(in: text, at: index) }
        return nil
    }

    /// A full-width full stop, exclamation, question mark or dot, then any
    /// closers, unless the closers run straight into a Han or kana letter:
    /// that is a quote inside a sentence, as when a quoted "see you." is
    /// followed at once by the kana for "she said".
    private static func cjkSentenceEnd(in text: String, at index: String.Index) -> String.Index? {
        var end = index
        while end < text.endIndex, text[end].isCJKEndMark { end = text.index(after: end) }
        let afterMarks = end
        while end < text.endIndex, text[end].isCJKCloser { end = text.index(after: end) }
        if end > afterMarks, end < text.endIndex, text[end].isCJK, text[end].isLetter { return nil }
        return endWithEmoji(in: text, from: end)
    }

    /// `.` `!` `?` and ellipses, then any closers, then a space, a line
    /// break, a CJK character or the block's end. Not an end: a single `.`
    /// after an abbreviation ("Dr."), or an ellipsis or a mark inside
    /// closers that runs on into a word that is not a capital ("I waited...
    /// and waited", "Hi!" she said).
    private static func latinSentenceEnd(in text: String, at index: String.Index) -> String.Index? {
        var end = index
        var marks = ""
        while end < text.endIndex, text[end].isLatinEndMark {
            marks.append(text[end])
            end = text.index(after: end)
        }
        let afterMarks = end
        while end < text.endIndex, text[end].isLatinCloser { end = text.index(after: end) }
        if end < text.endIndex, !text[end].isWhitespace, !text[end].isCJK { return nil }
        if marks == ".", end == afterMarks, abbreviations.contains(wordBefore(index, in: text)) { return nil }
        if marks.contains("\u{2026}") || marks.contains("..") || end > afterMarks {
            var next = end
            while next < text.endIndex, text[next] == " " || text[next] == "\t" { next = text.index(after: next) }
            if next < text.endIndex, !text[next].isNewline, !text[next].isUppercase { return nil }
        }
        return endWithEmoji(in: text, from: end)
    }

    /// Emoji right after an end, with single spaces between, stay with
    /// that sentence ("Best day ever! [party popper]").
    private static func endWithEmoji(in text: String, from start: String.Index) -> String.Index {
        var end = start
        var index = start
        while index < text.endIndex {
            if text[index] == " " {
                index = text.index(after: index)
            } else if text[index].isEmojiCharacter {
                index = text.index(after: index)
                end = index
            } else {
                break
            }
        }
        return end
    }

    /// A full stop after one of these ends no sentence: "Met Dr. Lee."
    /// The api's `_ABBREVIATIONS`.
    static let abbreviations: Set<String> = Set(
        "mr mrs ms mx dr prof sr jr st mt fr rev gen col capt lt sgt vs e.g i.e cf approx"
            .split(separator: " ").map(String.init)
    )

    /// The word just before the mark at `index`, lowercased: ASCII letters
    /// and dots starting with a letter, as the api's `_WORD_BEFORE`.
    private static func wordBefore(_ index: String.Index, in text: String) -> String {
        var start = index
        while start > text.startIndex {
            let previous = text.index(before: start)
            let character = text[previous]
            guard character == "." || (character.isASCII && character.isLetter) else { break }
            start = previous
        }
        return String(text[start..<index].drop { $0 == "." }).lowercased()
    }
}

extension Character {
    var isLatinEndMark: Bool { self == "." || self == "!" || self == "?" || self == "\u{2026}" }

    /// U+3002, U+FF01, U+FF1F, U+FF0E: the full-width full stop,
    /// exclamation and question marks, and dot.
    var isCJKEndMark: Bool { "\u{3002}\u{FF01}\u{FF1F}\u{FF0E}".contains(self) }

    var isEndMark: Bool { isLatinEndMark || isCJKEndMark }

    /// `" ' ) ]`, the right single and double quotes (U+2019, U+201D) and
    /// the right guillemet (U+00BB).
    var isLatinCloser: Bool { "\"')]\u{2019}\u{201D}\u{00BB}".contains(self) }

    /// The corner brackets (U+300D, U+300F), the full-width parenthesis
    /// (U+FF09), the right double and single quotes (U+201D, U+2019), the
    /// double and single angle brackets (U+300B, U+3009), the lenticular
    /// bracket (U+3011), and the ASCII `" ' )`.
    var isCJKCloser: Bool { "\u{300D}\u{300F}\u{FF09}\u{201D}\u{2019}\u{300B}\u{3009}\u{3011}\"')".contains(self) }

    /// CJK marks, kana, Han, and full-width forms.
    var isCJK: Bool {
        guard let value = unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(value) || (0x3400...0x4DBF).contains(value)
            || (0x4E00...0x9FFF).contains(value) || (0xFF00...0xFFEF).contains(value)
    }

    var isEmojiCharacter: Bool {
        guard let scalar = unicodeScalars.first else { return false }
        return scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0xFF)
    }
}

extension String {
    /// The string without the leading code points of `prefix`, which it
    /// starts with: counted in code points, so a Character that a prefix
    /// cut would merge stays exact.
    func droppingScalars(of prefix: String) -> String {
        String(String.UnicodeScalarView(unicodeScalars.dropFirst(prefix.unicodeScalars.count)))
    }
}
