import CoreGraphics
import Foundation

// Mira's new words on the page (ios #166, her canvas `add_text`). Split
// from MiraCanvasCoordinator.swift for the size caps.
extension MiraCanvasCoordinator {
    /// The view's measure, or the Kit's rough estimate where none is wired
    /// (tests, previews): the canvas re-fits a block's height as it draws it.
    var measure: MiraWordsLanding.Measure {
        measureText ?? { text, pointSize, _, width in
            Memory.estimatedTextHeight(text, pointSize: pointSize, width: width)
        }
    }

    /// New words on the page: the chips' title and caption, a create_note
    /// landed as words (older servers), and Mira's add_text.
    func settleWords(_ outcome: MiraOutcome, editor: CanvasViewModel) {
        let before = editor.items
        defer { noteLandedWords(on: editor, since: before) }
        switch outcome {
        case .titleAdded(let title, let receipt):
            landTitle(title, receipt: receipt, editor: editor)
        case .textAdded(let words, let receipt):
            // A caption reads under the page's content, not on top of it.
            editor.addText(
                words,
                at: CGPoint(x: MiraNoteConfig.pageWidth / 2, y: editor.contentBottom + 60),
                pointSize: 15,
                size: CGSize(width: 320, height: 60)
            )
            showReceipt(receipt, editor: editor)
        case .textPlaced(let additions, let edits, let handles):
            settleTextPlaced(additions, edits: edits, handles: handles, editor: editor)
        default:
            return
        }
    }

    /// The blocks that joined the page since `before`, in the order they
    /// joined it, for the canvas to bring into view (ios #358). The page
    /// was edited in the same step, so only new ids count.
    func noteLandedWords(on editor: CanvasViewModel, since before: [CanvasItem]) {
        let old = Set(before.map(\.id))
        let new = editor.items.map(\.id).filter { !old.contains($0) }
        if !new.isEmpty { landedWords = new }
    }

    /// Land the chips' title above the current topmost element, never on
    /// top of it: the box is sized to its words (two-line titles run taller
    /// than one), and when the headroom cannot fit it the page slides down
    /// rather than the title covering the content -- one undo step, so the
    /// receipt's Revert is one undo. Mira's own titles land the same
    /// (`MiraWordsLanding`).
    func landTitle(_ title: String, receipt: MiraReceipt, editor: CanvasViewModel) {
        _ = editor.landWords([TextAddition(text: title, role: .title)], edits: [], handles: [:], measure: measure)
        showReceipt(receipt, editor: editor)
    }

    /// The words, and any edits of the same turn, land as one undo step
    /// behind one receipt. Handles resolve here, against the page as it
    /// stands now: an element gone since the turn was sent leaves its words
    /// where the Text tool puts a new block, and its edits are dropped.
    func settleTextPlaced(
        _ additions: [TextAddition], edits: [ElementChange],
        handles: [String: CanvasItem.ID], editor: CanvasViewModel
    ) {
        let resolved = PageEditGuard.resolve(edits, handles: handles, canvasWidth: MiraNoteConfig.pageWidth)
        let landed = editor.landWords(additions, edits: resolved, handles: handles, measure: measure)
        let words = MiraWordsLanding.receipt(for: additions, slid: landed.slid)
        guard landed.edited else {
            showReceipt(words, editor: editor)
            return
        }
        let edit = Self.receipt(for: resolved, editor: editor)
        showReceipt(MiraReceipt(changed: String(appCopy: "\(words.changed) \(edit.changed)"), kept: words.kept),
                    editor: editor)
    }
}
