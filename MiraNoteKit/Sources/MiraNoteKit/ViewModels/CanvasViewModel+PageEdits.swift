import CoreGraphics
import Foundation

public extension CanvasViewModel {
    /// Apply one turn's worth of Mira edits as a single change.
    ///
    /// Takes exactly one snapshot and then mutates `memory.items`
    /// directly. It deliberately does NOT call `setTextPointSize`,
    /// `setTextColorName`, `bringToFront` or `sendToBack`: each of those
    /// snapshots itself, and `revert()` pops only one, so routing through
    /// them would leave Revert undoing a fraction of what the receipt
    /// claims.
    ///
    /// The two passes are the order, not a style choice. Mira computed
    /// her coordinates against the heights she was shown, so a point size
    /// must land and the box be re-measured BEFORE anything is placed
    /// against it.
    ///
    /// Returns false when nothing landed, so the caller can show a
    /// clarify card instead of a receipt for a change that never was.
    @discardableResult
    func applyPageEdits(_ changes: [ResolvedChange]) -> Bool {
        let before = memory.items
        // Every field dropped, or already as asked: no step, no receipt.
        guard applyPageEditsInPlace(changes) else { return false }
        commitAsOneStep(since: before)
        return true
    }
}

extension CanvasViewModel {
    /// Mira's new words (ios #166), with the edits of the same turn, as ONE
    /// undo step. The edits go first: she placed them against the page she
    /// saw, which had no new words yet, so landing the words first would
    /// see her coordinates put things on top of them. The words then land
    /// against the page as edited, sliding what is below to make room.
    func landWords(
        _ additions: [TextAddition], edits: [ResolvedChange],
        handles: [String: CanvasItem.ID], measure: @escaping MiraWordsLanding.Measure
    ) -> (edited: Bool, slid: Bool) {
        let before = memory.items
        let edited = applyPageEditsInPlace(edits)
        let landing = MiraWordsLanding.land(
            additions, on: memory.items, handles: handles,
            pageWidth: MiraNoteConfig.pageWidth, measure: measure
        )
        memory.items = landing.items
        commitAsOneStep(since: before)
        return (edited, landing.slid)
    }

    /// `applyPageEdits` without its undo step; true when anything changed.
    func applyPageEditsInPlace(_ changes: [ResolvedChange]) -> Bool {
        let live = changes.filter { index(of: $0.id) != nil }
        guard !live.isEmpty else { return false }
        let before = memory.items
        for change in live { applyStyle(change) }
        for change in live { applyGeometry(change) }
        return memory.items != before
    }

    /// The items as they are now, recorded as one undo step holding the
    /// page as it was (`before`) -- whatever the change took to make.
    func commitAsOneStep(since before: [CanvasItem]) {
        let after = memory.items
        guard after != before else { return }
        memory.items = before
        beginChange()
        memory.items = after
    }
}

private extension CanvasViewModel {
    /// Point size and colour, then the re-measure the existing resize
    /// intent always pairs with -- a size without it clips the text.
    func applyStyle(_ change: ResolvedChange) {
        guard let itemIndex = index(of: change.id),
              case .text(var block) = memory.items[itemIndex].content else { return }
        if let pointSize = change.pointSize { block.pointSize = pointSize }
        if let colorName = change.colorName { block.colorName = colorName }
        guard change.pointSize != nil || change.colorName != nil else { return }
        memory.items[itemIndex].content = .text(block)

        guard change.pointSize != nil else { return }
        let measured = max(36, Memory.estimatedTextHeight(
            block.text,
            pointSize: block.pointSize,
            width: memory.items[itemIndex].size.width
        ))
        let old = memory.items[itemIndex].size.height
        memory.items[itemIndex].size.height = measured
        memory.items[itemIndex].position.y += (measured - old) / 2
    }

    /// Size, position and stacking, against boxes that are now honest.
    /// Coordinates arrive as top-left corners; the editor stores centers.
    func applyGeometry(_ change: ResolvedChange) {
        guard let itemIndex = index(of: change.id) else { return }
        // The pure guard caps x at the right wall but cannot know how
        // WIDE the element is -- fully-inside lives here, where the real
        // box exists. The canvas scrolls down without limit, so only the
        // top edge is a wall; the left edge never goes negative.
        let pageWidth = max(1, canvasWidth ?? MiraNoteConfig.pageWidth)
        if let width = change.w {
            memory.items[itemIndex].size.width = min(pageWidth, max(44, CGFloat(width)))
        }
        if let height = change.h {
            memory.items[itemIndex].size.height = max(36, CGFloat(height))
        }
        let size = memory.items[itemIndex].size
        if let left = change.x {
            let clamped = min(max(CGFloat(left), 0), max(0, pageWidth - size.width))
            memory.items[itemIndex].position.x = clamped + size.width / 2
        }
        if let top = change.y {
            memory.items[itemIndex].position.y = max(CGFloat(top), 0) + size.height / 2
        }
        // Mira put it there: a new place, as a drag would be.
        if change.x != nil || change.y != nil { memory.items[itemIndex].fitOffset = nil }
        switch change.layer {
        case .front: memory.items[itemIndex].zIndex = topZ + 1
        case .back: memory.items[itemIndex].zIndex = bottomZ - 1
        case nil: break
        }
    }
}
