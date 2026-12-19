import CoreGraphics
import Foundation

/// Where the editor puts a new element, by kind: its Text, Image and Voice
/// tools, and, after a merge of a page made together, an element added
/// at once with someone else's on the same spot (`SharedPagePlacement`,
/// ios #340). Text, photos and voice clips go below what is there; a
/// sticker takes the free spot in view (`StickerSpot`). Page points.
public enum ElementSpot {
    /// Nothing is placed lower than this (the canvas's scroll cap).
    public static let lowest: CGFloat = 4000

    /// The lowest element's bottom edge; 0 on an empty page.
    public static func contentBottom(of items: [CanvasItem]) -> CGFloat {
        items.map { $0.position.y + $0.size.height / 2 }.max() ?? 0
    }

    /// A text block: centered, its middle 70 below what is there; on a
    /// near-empty page its top a third of the way down the card, clear of
    /// the keyboard and the text chrome.
    public static func text(size: CGSize, below bottom: CGFloat) -> CGPoint {
        let top = max(bottom + 70 - size.height / 2, 110)
        return CGPoint(x: MiraNoteConfig.pageWidth / 2, y: min(top + size.height / 2, lowest))
    }

    /// A photo: 60 below what is there, swayed left, centered or right by
    /// how many photos the page has already, so a few in a row stagger.
    public static func photo(size: CGSize, photosBefore: Int, below bottom: CGFloat) -> CGPoint {
        let sway: CGFloat = [-28, 0, 28][photosBefore % 3]
        return CGPoint(x: MiraNoteConfig.pageWidth / 2 + sway, y: min(bottom + 60 + size.height / 2, lowest))
    }

    /// A voice clip: on a blank page where screen 09 draws its marker,
    /// otherwise just below the lowest element.
    public static func sound(below bottom: CGFloat) -> CGPoint {
        CGPoint(x: 209, y: min(max(190, bottom + 60), lowest))
    }
}

/// A made sticker's Add (owner, 2026-10-19): it hops from the sheet onto a
/// free spot of the page in view in a quarter second, lands selected, and a
/// toast offers Undo -- no "tap where it should go".
public enum StickerSpot {
    public static let side = CanvasViewModel.placedStickerSide

    /// The free spot nearest the middle of `visible` (page points) where a
    /// box of `size` -- a sticker's, or a photo's -- overlaps no element,
    /// 8 pt clear; the middle itself when no spot is free.
    public static func find(in visible: CGRect, avoiding items: [CanvasItem],
                            size: CGSize = CGSize(width: StickerSpot.side, height: StickerSpot.side)) -> CGPoint {
        let anchor = CGPoint(x: visible.midX, y: visible.midY)
        let taken = items.map {
            CGRect(x: $0.position.x - $0.size.width / 2, y: $0.position.y - $0.size.height / 2,
                   width: $0.size.width, height: $0.size.height).insetBy(dx: -8, dy: -8)
        }
        let halfWidth = size.width / 2 + 8, halfHeight = size.height / 2 + 8
        var best: CGPoint?
        var bestDistance = CGFloat.infinity
        for spotY in stride(from: visible.minY + halfHeight, through: visible.maxY - halfHeight, by: 8) {
            for spotX in stride(from: visible.minX + halfWidth, through: visible.maxX - halfWidth, by: 8) {
                let box = CGRect(x: spotX - size.width / 2, y: spotY - size.height / 2,
                                 width: size.width, height: size.height)
                guard !taken.contains(where: { $0.intersects(box) }) else { continue }
                let distance = hypot(spotX - anchor.x, spotY - anchor.y)
                if distance < bestDistance {
                    best = CGPoint(x: spotX, y: spotY)
                    bestDistance = distance
                }
            }
        }
        return best ?? anchor
    }
}
