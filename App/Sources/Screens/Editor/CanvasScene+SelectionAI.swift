import MiraNoteKit
import SwiftUI

// MARK: - Text AI on selected words (#238)

/// What the writer has selected in the block being written.
enum WordSelection: Equatable {
    /// A caret, nothing but whitespace, or words an input method is still
    /// composing: the whole block, as before #238.
    case caret
    /// The whole block (Select All, a triple tap on one paragraph): today's
    /// whole-block calls.
    case wholeBlock
    case words(TextSelectionScope)

    init(_ range: NSRange?, in text: String, composing: Bool = false) {
        guard let range, let scope = TextSelectionScope(block: text, selection: range, composing: composing) else {
            self = .caret
            return
        }
        self = scope.isWholeBlock ? .wholeBlock : .words(scope)
    }

    var scope: TextSelectionScope? {
        if case .words(let scope) = self { return scope }
        return nil
    }
}

/// The words selected in the block when the caret left it for the chat box
/// (design.md Q1): the block's field keeps its selection there but draws
/// none, so the box's Send and its caption work from this. Taken when the
/// block's field ends editing, and let go when it takes the caret back --
/// its live selection counts again -- or when its words change.
struct WritingSelectionSnapshot: Equatable {
    private(set) var range: NSRange?

    /// `object` (a text view, from `textDidEndEditingNotification`) ended
    /// editing: if it is the block's field, its selection is kept.
    @MainActor
    mutating func fieldEnded(_ object: Any?) {
        guard let input = object as? UIView & UITextInput,
              input.accessibilityIdentifier == WrittenSelection.identifier else { return }
        guard let picked = WrittenSelection.selection(of: input), picked.range.length > 0, !picked.composing else {
            range = nil
            return
        }
        range = picked.range
    }

    /// `object` began editing: the block's field taking the caret back.
    @MainActor
    mutating func fieldBegan(_ object: Any?) {
        guard (object as? UIView)?.accessibilityIdentifier == WrittenSelection.identifier else { return }
        range = nil
    }

    mutating func clear() { range = nil }
}

extension CanvasScene {
    // MARK: Taking the selection

    /// What is selected in the block now: its live selection while it has
    /// the caret, what it kept while the caret is in the chat box.
    func currentWordSelection() -> WordSelection {
        guard let text = editingBlock?.text else { return .caret }
        if writingAskFocus { return WordSelection(writingSnapshot.range, in: text) }
        guard let input = WrittenSelection.field, input.isFirstResponder, WrittenSelection.words(of: input) == text,
              let picked = WrittenSelection.selection(of: input) else { return .caret }
        return WordSelection(picked.range, in: text, composing: picked.composing)
    }

    /// Matches the session to the words selected at a chip tap or Send
    /// (design.md Q5). The same words, or only a caret while a version
    /// shows, keep it. Other words, the whole block after selected words,
    /// or a caret with no version showing start a new session; a version
    /// on the page is kept first, as one undo step.
    func rescope(to selection: WordSelection) {
        guard let state = rewrite else { return }
        let scope: TextSelectionScope?
        switch selection {
        case .caret:
            guard !state.showsAVersion, state.scope != nil else { return }
            scope = nil
        case .wholeBlock:
            guard state.scope != nil else { return }
            scope = nil
        case .words(let words):
            guard words.range != state.shownWords else { return }
            scope = words
        }
        finishRewrite()
        startRewrite(scope: scope)
    }

    // MARK: Asking for a version of the selected words

    /// A chip's version of the session's selected words, fetched once.
    func fetchSelectedVersion(_ choice: TextRewriteSession.Choice, of state: RewriteState, in id: CanvasItem.ID) {
        guard let scope = state.scope else { return }
        let source = state.session.original
        Task {
            do {
                let (text, words) = try await selectedVersion(choice, of: scope, in: source)
                guard var now = rewrite, now.original.id == id, now.scope == scope else { return }
                now.newWords[choice] = words
                let shown = now.session.resolve(choice, of: source, with: text)
                rewrite = now
                if let shown { showSelectedVersion(shown, in: id) }
            } catch {
                guard var now = rewrite, now.original.id == id, now.scope == scope else { return }
                now.session.fail(choice, of: source)
                rewrite = now
                showHint(AIConsentError.message(for: error)
                    ?? String(appCopy: "Couldn't rewrite -- try again?"), about: .ask)
            }
        }
    }

    /// The whole block with the chip's change to the selected words, and
    /// where the new words sit. Clean up changes only the selected words.
    /// Expand inserts after the sentence where they end (E3), or, when only
    /// whitespace follows that point, is today's Expand on the whole block.
    private func selectedVersion(
        _ choice: TextRewriteSession.Choice, of scope: TextSelectionScope, in source: String
    ) async throws -> (String, NSRange) {
        switch choice {
        case .original:
            return (source, scope.range)
        case .clean:
            let words = try await mira.rewriteText(scope.selected, mode: .clean, around: scope.surroundings)
            return scope.splice(words)
        case .expand:
            let split = ExpandInsertPoint.split(scope)
            if let request = split.request, let spliced = split.splice(try await mira.expandText(inserting: request)) {
                return spliced
            }
            let expanded = try await mira.rewriteText(source, mode: .expand)
            return (expanded, Self.addition(to: source, in: expanded))
        }
    }

    /// What today's Expand added after the block: past the words the two
    /// share, without the joint's whitespace.
    static func addition(to block: String, in expanded: String) -> NSRange {
        var old = block.startIndex
        var shared = expanded.startIndex
        while old < block.endIndex, shared < expanded.endIndex, block[old] == expanded[shared] {
            old = block.index(after: old)
            shared = expanded.index(after: shared)
        }
        let rest = expanded[shared...]
        guard let first = rest.firstIndex(where: { !$0.isWhitespace }),
              let last = rest.lastIndex(where: { !$0.isWhitespace }) else {
            return NSRange(location: expanded.utf16.count, length: 0)
        }
        return NSRange(first...last, in: expanded)
    }

    /// Send's rewrite as the whole block: of the selected words, with where
    /// the new words sit, or of the whole block, as before.
    func requestedRewrite(
        of source: String, scope: TextSelectionScope?, asked words: String
    ) async throws -> (text: String, words: NSRange?) {
        guard let scope else { return (try await mira.rewriteText(source, asked: words), nil) }
        let spliced = scope.splice(try await mira.rewriteText(scope.selected, asked: words, around: scope.surroundings))
        return (spliced.text, spliced.range)
    }

    /// Shows a version of the selected words in place, selects its new
    /// words and says what changed.
    func showSelectedVersion(_ text: String, in id: CanvasItem.ID) {
        guard let editing = editor.editingTextItemID, editing == id else { return }
        editor.setText(itemID: id, to: text)
        remeasureEditedText(id)
        selectShownWords()
        announceSelectedVersion()
    }

    // MARK: Selecting the new words

    /// Selects the shown version's words: the new words, or the original
    /// words for Original.
    func selectShownWords() {
        guard let state = rewrite, let range = state.shownWords else { return }
        selectWrittenWords(range, in: state.session.shownText)
    }

    /// Selects `range` once the block's field holds `text` and has the
    /// caret. The words are written through the page model, and SwiftUI
    /// gives them to the field on its next update, which leaves the caret
    /// at the block's end (probed): the selection is set on the next
    /// main-actor turn after that, retried for up to a second while the
    /// field catches up or takes the caret back (Send). Never when the block
    /// lost the caret to something else, such as a first-use sheet.
    func selectWrittenWords(_ range: NSRange, in text: String) {
        Task { @MainActor in
            for _ in 0..<60 {
                await Task.yield()
                if WrittenSelection.select(range, in: text) { return }
                guard editor.editingTextItemID != nil else { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    // MARK: Saying what changed

    /// VoiceOver hears the change: "Mira added: ..." for Expand, "Changed
    /// the selected words." for Clean up and Send.
    func announceSelectedVersion() {
        guard let state = rewrite, state.showsAVersion, let range = state.shownWords else { return }
        let line: String
        if state.session.selected == .expand {
            let added = (state.session.shownText as NSString).substring(with: range)
            line = String(appCopy: "Mira added: \(added)")
        } else {
            line = String(appCopy: "Changed the selected words.")
        }
        AccessibilityNotification.Announcement(line).post()
        #if DEBUG
        UITestAnnouncement.said(line)
        #endif
    }

    // MARK: Undo

    /// A version of selected words is being kept: one header Undo takes it
    /// back, and the words it replaced are selected again.
    func noteKept(_ state: RewriteState) {
        guard let scope = state.scope, state.session.shownText != state.session.original,
              case .text(let block) = state.original.content, block.text == state.session.original else { return }
        restoredSelection = RestoredSelection(itemID: state.original.id, text: block.text, range: scope.range)
    }

    /// After the header Undo: the words a kept version replaced, selected
    /// again when the block is back as it was. Returns their scope.
    func reselectAfterUndo() -> TextSelectionScope? {
        guard let saved = restoredSelection, editor.editingTextItemID == saved.itemID,
              editingBlock?.text == saved.text else { return nil }
        restoredSelection = nil
        selectWrittenWords(saved.range, in: saved.text)
        return TextSelectionScope(block: saved.text, selection: saved.range)
    }

    // MARK: The chat box

    /// Typing or dictation changed the words: the selected words' scope
    /// ends, and the whole block is the next call's.
    func noteWordsChanged(_ text: String) {
        if rewrite.map({ $0.session.shownText != text }) ?? true { writingSnapshot.clear() }
        guard var state = rewrite, state.scope != nil, text != state.session.shownText else { return }
        state.endScope()
        rewrite = state
    }

    /// The caption over the rows while the caret is in the chat box with
    /// words selected in the block: the system draws no selection in a
    /// field without focus (probed).
    var selectionCaption: String? {
        guard writingAskFocus, let words = currentWordSelection().scope?.selected else { return nil }
        return String(appCopy: "Selected words: \u{201C}\(Self.captionWords(words))\u{201D}")
    }

    /// The selected words on one line, at most 30 Characters, cut in the
    /// middle.
    static func captionWords(_ words: String, limit: Int = 30) -> String {
        let line = String(words.map { $0.isNewline ? " " : $0 })
        guard line.count > limit else { return line }
        let head = (limit - 1) / 2
        return String(line.prefix(head)) + "\u{2026}" + String(line.suffix(limit - 1 - head))
    }
}

#if DEBUG
extension WrittenSelection {
    /// -UITEST probe: the block's selection, "20..<26", or "" for a caret.
    static var debugRange: String {
        guard let input = field, let picked = selection(of: input), picked.range.length > 0 else { return "" }
        return "\(picked.range.location)..<\(NSMaxRange(picked.range))"
    }

    /// -UITEST probe: each word of the block (its first time) and the
    /// center of it on screen, in points, for a test's double tap.
    static var debugWordCenters: [String: [Double]] {
        guard let input = field, let text = words(of: input),
              let pattern = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}']+") else { return [:] }
        var centers: [String: [Double]] = [:]
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
            let word = (text as NSString).substring(with: match.range)
            guard centers[word] == nil,
                  let start = input.position(from: input.beginningOfDocument, offset: match.range.location),
                  let end = input.position(from: start, offset: match.range.length),
                  let range = input.textRange(from: start, to: end) else { continue }
            let frame = input.convert(input.firstRect(for: range), to: nil)
            centers[word] = [(frame.midX * 10).rounded() / 10, (frame.midY * 10).rounded() / 10]
        }
        return centers
    }
}
#endif
