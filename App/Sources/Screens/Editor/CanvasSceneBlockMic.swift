import SwiftUI

// MARK: - The block mic

extension CanvasScene {
    /// The block mic at rest sits beside the block, never over it
    /// (`restingMicSpot`); its take is a capsule just under the block
    /// (over it when the text tools leave no room), its trailing end
    /// there. Both stay on the screen, above the text tools (`toolsTop`,
    /// global) -- a tall block's middle may be under them.
    func blockMic(on block: CGRect, in screen: CGRect, above toolsTop: CGFloat?) -> some View {
        let dictation = writingDictation(into: .block)
        let spot: CGPoint
        if dictation == .idle {
            spot = Self.restingMicSpot(on: block, in: screen, above: toolsTop)
        } else {
            let half = BlockMic.takeWidth / 2, halfHeight: CGFloat = 27
            let edge = block.maxX + 6 - screen.minX
            let across = min(max(edge + 17 - half, half + 8), screen.width - half - 8)
            let lowest = (toolsTop ?? screen.maxY) - screen.minY - 8 - halfHeight
            let highest = screen.height * 0.1 + halfHeight
            var down = block.maxY + 6 + 8 + 27 - screen.minY
            if down > lowest { down = block.minY - 6 - 8 - 27 - screen.minY }
            spot = CGPoint(x: across, y: min(max(down, highest), lowest))
        }
        return BlockMic(
            dictation: dictation,
            recorder: dictating && dictationInto == .block ? recorder : nil,
            // While the box's take listens, the block's mic waits.
            held: writingDictation(into: .ask).isListening,
            // The caption, when it is about this mic's take (#292).
            note: dictationHintMic == .block ? dictationHint : nil,
            onMic: { tapDictation(into: .block) },
            // The x: the take ends, nothing kept.
            onCancel: cancelDictationIfNeeded,
            onFinish: stopDictation,
            onSystemStop: stopDictationForBackground
        )
        .environment(\.overPageRim, overPageRim)
        .position(spot)
    }

    /// The rim of the parts that float over the page, for what it wears
    /// (`PageChromeRim`): nil keeps their own.
    var overPageRim: Color? {
        PageChromeRim.rim(pageColor: editor.memory.pageColorName, painted: !editor.memory.backgroundFileName.isEmpty)
    }

    /// Where the block mic at rest sits, in `screen`'s space: on the
    /// block's dashed frame (6 outside it), halfway down its trailing edge
    /// -- or, with no room there, its leading edge. A block as wide as the
    /// screen leaves room on neither side: the mic sits just above the
    /// block's top trailing corner, or just below its bottom one when the
    /// page's top leaves no room. It never covers the block (#292), short
    /// of a block that fills the whole page between the header and the
    /// text tools. Its 44 pt target stays 8 inside the screen's sides,
    /// under the header's band and above the text tools (`toolsTop`).
    static func restingMicSpot(on block: CGRect, in screen: CGRect, above toolsTop: CGFloat?) -> CGPoint {
        let half: CGFloat = 22
        let left = half + 8, right = screen.width - half - 8
        let top = screen.height * 0.1 + half
        let bottom = (toolsTop ?? screen.maxY) - screen.minY - 8 - half
        let trailing = block.maxX + 6 - screen.minX, leading = block.minX - 6 - screen.minX
        let beside = min(max(block.midY - screen.minY, top), bottom)
        if trailing >= left, trailing <= right { return CGPoint(x: trailing, y: beside) }
        if leading >= left, leading <= right { return CGPoint(x: leading, y: beside) }
        let across = min(max(trailing, left), right)
        let above = block.minY - 6 - half - screen.minY
        if above >= top { return CGPoint(x: across, y: min(above, bottom)) }
        let below = block.maxY + 6 + half - screen.minY
        return CGPoint(x: across, y: min(max(below, top), bottom))
    }
}
