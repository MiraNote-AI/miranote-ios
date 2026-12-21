import CoreGraphics

/// Where the canvas scrolls to show Mira's new words once they land
/// (ios #358), in page points. The clear part of the card is what it shows
/// above the receipt, `margin` inside it at the top and the bottom:
///
/// - words already in the clear part: the page holds still;
/// - words that fit in it: they all come in, the page moving as little as
///   that takes (a title above the card scrolls up to it, words below or
///   under the receipt come up clear of it);
/// - words that do not fit: the top of the first block Mira wrote shows at
///   the clear part's top.
public enum MiraWordsReveal {
    /// Room kept between the words and the card's top, or the receipt.
    public static let margin: CGFloat = 16

    /// The page offset to scroll to (page points from the page's top), or
    /// nil to leave the page where it is.
    /// - Parameters:
    ///   - blocks: the new words' boxes, in the order Mira wrote them.
    ///   - visible: the page as the card shows it: its top is the scroll
    ///     offset, its height the card's.
    ///   - coveredBelow: how much of the card's foot the receipt covers.
    ///   - pageHeight: how far the page scrolls: its full height.
    public static func offset(
        showing blocks: [CGRect], visible: CGRect, coveredBelow: CGFloat, pageHeight: CGFloat
    ) -> CGFloat? {
        guard let first = blocks.first else { return nil }
        let words = blocks.dropFirst().reduce(first) { $0.union($1) }
        let clearTop = visible.minY + margin
        let clearBottom = visible.maxY - coveredBelow - margin
        if words.minY >= clearTop - 0.5, words.maxY <= clearBottom + 0.5 { return nil }
        let target: CGFloat
        if words.height > clearBottom - clearTop {
            target = first.minY - margin
        } else if words.minY < clearTop {
            target = words.minY - margin
        } else {
            target = words.maxY + margin + coveredBelow - visible.height
        }
        let scroll = min(max(0, target), max(0, pageHeight - visible.height))
        return abs(scroll - visible.minY) < 0.5 ? nil : scroll
    }
}
