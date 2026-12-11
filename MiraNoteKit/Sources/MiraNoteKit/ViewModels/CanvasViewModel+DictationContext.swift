import Foundation

// The editor's hooks into the on-device dictation lexicon and correction
// list (split from CanvasViewModel.swift for the file-length cap).
extension CanvasViewModel {
    /// Remembers `text` as the raw result of a dictation insertion into
    /// `itemID`'s block -- the baseline a later edit (caught when the
    /// editing session on it ends) is checked against for a learned
    /// correction.
    public func noteDictationInsertion(itemID: CanvasItem.ID, text: String, words: String) {
        Task { await DictationContextStore.shared.noteDictationBaseline(itemID: itemID, text: text, words: words) }
    }

    /// The page's text just before where dictated words will land in
    /// `itemID`'s block: the text blocks ahead of it on the page, then the
    /// block's own text up to `caret` (a UTF-16 offset; nil = its end),
    /// cut to the last 300 characters -- the recognition context sent
    /// with the take, nil when there is none.
    public func dictationHistory(itemID: CanvasItem.ID, caret: Int?) -> String? {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              case .text(let block) = items[index].content else { return nil }
        let utf16 = block.text.utf16
        let offset = min(max(caret ?? utf16.count, 0), utf16.count)
        let end = utf16.index(utf16.startIndex, offsetBy: offset).samePosition(in: block.text) ?? block.text.endIndex
        let earlier = items[..<index].compactMap { item -> String? in
            guard case .text(let other) = item.content, !other.text.isEmpty else { return nil }
            return other.text
        }
        let history = (earlier + [String(block.text[..<end])]).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return history.isEmpty ? nil : String(history.suffix(TranscriptionContext.maxHistory))
    }

    /// Called once an editing session on `itemID` ends (from
    /// `editingTextItemID`'s `didSet`): diffs its current text against the
    /// dictation baseline, if any, and records a correction pair when the
    /// edit is a short replacement.
    func captureDictationCorrectionIfNeeded(for itemID: CanvasItem.ID) {
        guard case .text(let block)? = item(itemID)?.content else { return }
        let text = block.text
        Task { await DictationContextStore.shared.captureCorrection(itemID: itemID, currentText: text) }
    }
}
