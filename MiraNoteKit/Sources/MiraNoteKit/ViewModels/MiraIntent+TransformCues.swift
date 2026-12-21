import Foundation

// The text transform cues of the Mira cue router, and the asks for new
// words that carry one ("write a softer caption"). Split from
// MiraIntent.swift for the type-body size cap.
extension MiraIntent {
    /// The transform an ask names, by substring, in the order classify has
    /// always tried them -- unless it asks for NEW words with no text block
    /// selected (ios #358). "write a softer caption" then goes on to Mira,
    /// who writes a new block; before, it polished the longest block. With
    /// a block selected, the cue still rewrites that block.
    @MainActor
    static func transformAsk(_ lowered: String, editor: CanvasViewModel) -> TextTransformMode? {
        guard let mode = transformCue(lowered) else { return nil }
        if selectedTextBlock(editor: editor) == nil, asksForNewWords(lowered) {
            return nil
        }
        return mode
    }

    private static func transformCue(_ lowered: String) -> TextTransformMode? {
        if ["polish", "warmer", "softer"].contains(where: lowered.contains) { return .polish }
        if ["expand", "longer"].contains(where: lowered.contains) { return .expand }
        if ["shorten", "shorter"].contains(where: lowered.contains) { return .shorten }
        if ["clean", "tighten"].contains(where: lowered.contains) { return .clean }
        return nil
    }

    /// Verbs that put words on the page, matched as whole words:
    /// "rewrite this to be shorter" changes the words that are there. "make"
    /// alone is a rewrite ("make the title shorter"); "make me" asks for words.
    private static let writingVerbs = [
        "write", "add", "compose", "put", "give me", "make me", "draft", "create", "suggest", "need"
    ]

    /// Nouns for words: the photo guard's, plus the kinds of words Mira
    /// writes. Chinese has no transform cues, so only the Latin ones count.
    private static let newWordNouns = Set(wordNouns + [
        "title", "titles", "heading", "paragraph", "paragraphs", "poem", "poems",
        "quote", "quotes", "note", "notes"
    ])

    /// Words that point at words already on the page ("the caption"), and
    /// words that bring in new ones ("a caption").
    private static let pointingWords: Set<String> = [
        "the", "this", "that", "these", "those", "my", "our", "your", "its", "their"
    ]
    private static let freshWords: Set<String> = ["a", "an", "another", "some", "new", "one"]

    /// An ask for words to be written: a verb for writing, and a noun for
    /// words the page does not have yet. "write a softer caption" asks for
    /// a caption; "write the title shorter" and "add more to the text to
    /// make it longer" name words that are there. The nearest determiner
    /// within three words before the noun decides; none counts as new
    /// ("write softer captions").
    static func asksForNewWords(_ lowered: String) -> Bool {
        guard usesAny(writingVerbs, in: lowered) else { return false }
        let words = lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return words.indices.contains { index in
            guard newWordNouns.contains(words[index]) else { return false }
            let before = words[max(0, index - 3)..<index].reversed()
            let determiner = before.first { pointingWords.contains($0) || freshWords.contains($0) }
            return determiner.map { !pointingWords.contains($0) } ?? true
        }
    }

    /// Does the ask name a kind of words a word ask writes (title, quote,
    /// poem, ...)? Read from the word-ask nouns, so the two cannot drift.
    static func namesWordsToWrite(_ lowered: String) -> Bool {
        lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .contains { newWordNouns.contains(String($0)) }
    }

    /// Does the photo filter's cue yield to the words (ios #358)? For a word
    /// ask ("write a warmer title"), or for words named without naming the
    /// photo ("Make the text warmer"). An ask that names the photo keeps the
    /// instant filter, as before: "make the photo under the title warmer",
    /// "make the photo caption warmer". `wantsWords` is the photo guard's.
    static func filterYieldsToWords(_ lowered: String, wantsWords: Bool) -> Bool {
        if asksForNewWords(lowered) { return true }
        let namesThePhoto = nonTextNouns.contains(where: lowered.contains)
        return (wantsWords || namesWordsToWrite(lowered)) && !namesThePhoto
    }
}
