import CoreGraphics
import Foundation

/// After the merge of a page made together (ios #340): two people adding
/// at once each get the editor's next free spot on their own copy, often
/// the same one, so the merged page would draw their additions on top of
/// each other. An element mine added since base that overlaps an element
/// theirs added since base moves to where the editor puts a new element of
/// its kind on the merged page (`ElementSpot`, `StickerSpot`). Theirs's
/// elements, elements base had, and anything both added under one id never
/// move; a moved element stays the saver's, so authors are unchanged.
/// Pure: the 409 loop calls it after `SharedPageMerge.merge`.
public enum SharedPagePlacement {
    /// How much of the page a sticker's free-spot search looks at, around
    /// where mine put it: about the page in view on a phone, as the
    /// sticker panel's Add searches the page in view.
    public static let stickerWindow: CGFloat = 600

    public struct Result: Equatable, Sendable {
        public var doc: SharedPageDoc
        /// The elements moved, in the order they were placed.
        public var moved: [UUID]
    }

    public static func separate(_ merged: SharedPageDoc, base: SharedPageDoc, mine: SharedPageDoc,
                                theirs: SharedPageDoc) -> Result {
        let inBase = Set(base.memory.items.map(\.id))
        let mineAdded = Set(mine.memory.items.map(\.id)).subtracting(inBase)
        let theirsAdded = Set(theirs.memory.items.map(\.id)).subtracting(inBase)
        let onlyMine = mineAdded.subtracting(theirsAdded), onlyTheirs = theirsAdded.subtracting(mineAdded)
        var items = merged.memory.items
        var moved: [UUID] = []
        for index in items.indices where onlyMine.contains(items[index].id) {
            let item = items[index]
            let theirsFrames = items.filter { onlyTheirs.contains($0.id) }.map(frame)
            guard theirsFrames.contains(where: { overlaps(frame(item), $0) }) else { continue }
            let others = items.indices.filter { $0 != index }.map { items[$0] }
            items[index].position = spot(for: item, among: others)
            // Put somewhere new: what text fits did to it no longer applies.
            items[index].fitOffset = nil
            moved.append(item.id)
        }
        var doc = merged
        doc.memory.items = items
        return Result(doc: doc, moved: moved)
    }

    /// Where the editor would put `item` new on a page holding `others`.
    /// Text, photos and voice clips go below what is there, and a tall one
    /// moves down further until it clears everything (but never below
    /// `ElementSpot.lowest`, where a full page leaves it); a sticker takes
    /// the free spot nearest where it was, in a window of the page about
    /// one screen high, or that window's middle when none is free.
    static func spot(for item: CanvasItem, among others: [CanvasItem]) -> CGPoint {
        let bottom = ElementSpot.contentBottom(of: others)
        var spot: CGPoint
        switch item.content {
        case .text:
            spot = ElementSpot.text(size: item.size, below: bottom)
        case .image:
            let photos = others.filter { if case .image = $0.content { return true } else { return false } }.count
            spot = ElementSpot.photo(size: item.size, photosBefore: photos, below: bottom)
        case .sound:
            spot = ElementSpot.sound(below: bottom)
        case .sticker:
            let top = max(0, item.position.y - stickerWindow / 2)
            let window = CGRect(x: 0, y: top, width: MiraNoteConfig.pageWidth, height: stickerWindow)
            return StickerSpot.find(in: window, avoiding: others, size: item.size)
        }
        let frames = others.map(frame)
        while spot.y < ElementSpot.lowest, frames.contains(where: { overlaps(box(at: spot, size: item.size), $0) }) {
            spot.y = min(spot.y + 8, ElementSpot.lowest)
        }
        return spot
    }

    static func frame(_ item: CanvasItem) -> CGRect {
        box(at: item.position, size: item.size)
    }

    static func box(at center: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    /// Drawn over each other: the frames share some area, not only an edge.
    static func overlaps(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        let shared = lhs.intersection(rhs)
        return !shared.isNull && shared.width > 0 && shared.height > 0
    }
}
