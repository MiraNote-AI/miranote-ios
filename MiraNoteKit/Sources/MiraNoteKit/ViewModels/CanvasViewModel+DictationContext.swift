import Foundation

// The editor's hooks into the on-device dictation lexicon and correction
// list (split from CanvasViewModel.swift for the file-length cap).
extension CanvasViewModel {
    /// Remembers `text` as the raw result of a dictation insertion into
    /// `itemID`'s block -- the baseline a later edit (caught when the
    /// editing session on it ends) is checked against for a learned
    /// correction.
    public func noteDictationInsertion(itemID: CanvasItem.ID, text: String) {
        Task { await DictationContextStore.shared.noteDictationBaseline(itemID: itemID, text: text) }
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
