import Foundation

/// Selected words in the block being written (#238): the words Clean up
/// and the chat box's Go change, and the words Expand's sentences follow.
/// Built from the block's words and the field's selection, a UTF-16
/// `NSRange` as `UITextInput` gives it.
///
/// - Part of a word is widened to the whole word. Han, kana and the other
///   scripts written without spaces are kept as selected.
/// - Spaces and line breaks at the selection's ends are trimmed and kept
///   outside it, in `before` and `after`, so they come back around the
///   splice.
/// - No selection, only whitespace, or words an input method is still
///   composing give nil: the whole block, as with a caret.
///
/// `before + selected + after` is always the block. Code points (what the
/// service counts), UTF-16 (what the field counts) and Characters are
/// converted here and in `ExpandInsertPoint` only.
public struct TextSelectionScope: Equatable, Sendable {
    /// The selected words, widened to whole words and trimmed.
    public let selected: String
    /// The block before the selected words, in full.
    public let before: String
    /// The block after the selected words, in full.
    public let after: String
    /// Where `selected` sits in the block, in UTF-16 units.
    public let range: NSRange

    /// The scope of `selection` in `block`, or nil for the whole block.
    /// `composing`: the field has marked text (an input method is
    /// composing), which is not the writer's words yet.
    public init?(block: String, selection: NSRange, composing: Bool = false) {
        guard !composing, let bounds = block.characterBounds(of: selection) else { return nil }
        var lower = bounds.lowerBound
        var upper = bounds.upperBound
        while lower < upper, block[lower].isWhitespace { lower = block.index(after: lower) }
        while upper > lower, block[block.index(before: upper)].isWhitespace { upper = block.index(before: upper) }
        guard lower < upper else { return nil }
        while block.joinsWord(at: lower) { lower = block.index(before: lower) }
        while block.joinsWord(at: upper) { upper = block.index(after: upper) }
        selected = String(block[lower..<upper])
        before = String(block[..<lower])
        after = String(block[upper...])
        range = NSRange(location: lower.utf16Offset(in: block), length: selected.utf16.count)
    }

    /// The whole block is selected (Select All, a triple tap on a block of
    /// one paragraph): nothing but whitespace around the words. Its calls
    /// are today's whole-block calls.
    public var isWholeBlock: Bool {
        before.allSatisfy(\.isWhitespace) && after.allSatisfy(\.isWhitespace)
    }

    /// The words around the selection as the text service is sent them.
    public var surroundings: TextSurroundings {
        TextSurroundings(before: before, after: after)
    }

    /// The block with `replacement` in place of the selected words, from
    /// the full `before` and `after`, and where the replacement sits in it
    /// (UTF-16), for selecting the new words. Whitespace at the
    /// replacement's ends is dropped: the block's own stays around it.
    public func splice(_ replacement: String) -> (text: String, range: NSRange) {
        let words = replacement.trimmedOfWhitespace
        return (before + words + after, NSRange(location: before.utf16.count, length: words.utf16.count))
    }
}

/// The words around selected words in their block, as the text service is
/// sent them (`before` and `after`, #238): each side at most
/// `sideLimit` code points, cut on its far side at whole Characters, so
/// the words next to the selection always go. The app keeps the block's
/// full words for the splice.
public struct TextSurroundings: Equatable, Sendable {
    /// The service's cap on each side (api `SELECTION_SIDE_CAP`), in code
    /// points, as Python counts a string's length.
    public static let sideLimit = 4000

    /// The end of the block before the selected words.
    public let before: String
    /// The start of the block after the selected words.
    public let after: String

    public init(before: String, after: String) {
        self.before = before.trailingWholeCharacters(upTo: Self.sideLimit)
        self.after = after.wholeCharacters(upTo: Self.sideLimit)
    }
}

extension String {
    /// The trailing whole Characters whose code points come to at most
    /// `limit`: `wholeCharacters(upTo:)` from the other end. Only a last
    /// Character longer than `limit` on its own is cut inside.
    func trailingWholeCharacters(upTo limit: Int) -> String {
        var used = 0
        var start = endIndex
        while start > startIndex {
            let previous = index(before: start)
            let size = self[previous].unicodeScalars.count
            guard used + size <= limit else { break }
            used += size
            start = previous
        }
        if start == endIndex, !isEmpty {
            return String(String.UnicodeScalarView(unicodeScalars.suffix(limit)))
        }
        return String(self[start...])
    }

    /// `range` (UTF-16) widened to whole Characters: a range that ends
    /// inside an emoji or a letter with its accent takes all of it. Nil for
    /// an empty range or one outside the text.
    func characterBounds(of range: NSRange) -> Range<String.Index>? {
        guard range.location != NSNotFound, range.location >= 0, range.length > 0 else { return nil }
        let count = utf16.count
        let lower = range.location
        let (end, overflow) = range.location.addingReportingOverflow(range.length)
        let upper = overflow ? count : Swift.min(end, count)
        guard lower < upper else { return nil }
        var offset = 0
        var start: String.Index?
        var finish: String.Index?
        for index in indices {
            if start == nil, offset + self[index].utf16.count > lower { start = index }
            if finish == nil, offset >= upper { finish = index }
            offset += self[index].utf16.count
        }
        guard let start else { return nil }
        return start..<(finish ?? endIndex)
    }

    /// The word goes on across `index`: word characters on both sides, or
    /// an apostrophe inside a word ("don't"). Never in scripts written
    /// without spaces, where any run of letters would be "one word".
    func joinsWord(at index: String.Index) -> Bool {
        guard index > startIndex, index < endIndex else { return false }
        let left = self.index(before: index)
        if self[left].isWordCharacter, self[index].isWordCharacter { return true }
        if self[index].isApostrophe, self[left].isWordCharacter {
            let next = self.index(after: index)
            return next < endIndex && self[next].isWordCharacter
        }
        if self[left].isApostrophe, self[index].isWordCharacter, left > startIndex {
            return self[self.index(before: left)].isWordCharacter
        }
        return false
    }

    /// The string without whitespace or line breaks at its ends.
    var trimmedOfWhitespace: String {
        guard let first = firstIndex(where: { !$0.isWhitespace }),
              let last = lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(self[first...last])
    }
}

extension Character {
    /// A letter or digit of a script that puts spaces between words.
    var isWordCharacter: Bool {
        (isLetter || isNumber) && !isSpacelessScript
    }

    var isApostrophe: Bool { self == "'" || self == "\u{2019}" }

    /// Han, kana and the other scripts written without spaces between
    /// words, whose selections are kept as they are.
    var isSpacelessScript: Bool {
        guard let value = unicodeScalars.first?.value else { return false }
        return Self.spacelessRanges.contains { $0.contains(value) }
    }

    private static let spacelessRanges: [ClosedRange<UInt32>] = [
        0x0E00...0x0EFF,   // Thai, Lao
        0x1000...0x109F,   // Myanmar
        0x1780...0x17FF,   // Khmer
        0x3000...0x30FF,   // CJK marks, hiragana, katakana
        0x31F0...0x31FF,   // katakana extensions
        0x3400...0x4DBF,   // Han extension A
        0x4E00...0x9FFF,   // Han
        0xF900...0xFAFF,   // Han compatibility
        0xFF66...0xFF9F,   // half-width katakana
        0x20000...0x3FFFF  // Han extensions B and later
    ]
}
