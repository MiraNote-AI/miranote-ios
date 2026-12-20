import CoreGraphics
import Foundation

/// The Text tool's new block (handoff screens 11-20): Josefin Medium 21,
/// ink #293322, 230 wide. The editor's Text tool (`TextFace`) and Mira's
/// words share it, so the two cannot drift apart.
public enum NewTextBlock {
    public static let fontName = "Josefin Sans"
    public static let pointSize: CGFloat = 21
    public static let colorName = "#293322"
    public static let width: CGFloat = 230
}

extension TextAddition.Role {
    /// A title is 30 pt and a caption 15 pt ink, as the chips' own words
    /// always were; a passage is set as the Text tool sets a new block.
    var pointSize: CGFloat {
        switch self {
        case .title: return 30
        case .caption: return 15
        case .text: return NewTextBlock.pointSize
        }
    }

    var fontName: String { self == .text ? NewTextBlock.fontName : "" }
    var colorName: String { self == .text ? NewTextBlock.colorName : "ink" }
}

/// Where Mira's new words land (ios #166), worked out on a copy of the page
/// so the caller can commit the whole turn as one undo step:
///
/// - a title: above the topmost element, the page sliding down when there
///   is no headroom (the chips' title has always landed so);
/// - words `below` an element that is still there: centred under it, 12
///   below it (or below the words already put under it this turn), at least
///   the Text tool's width; whatever below would overlap slides down, all of
///   it by one amount, as a title slides the page;
/// - anything else: where the Text tool puts a new block -- the same top,
///   grown down to fit the words, as typing grows a block.
enum MiraWordsLanding {
    /// A text block's height for its words, face and width.
    typealias Measure = (_ text: String, _ pointSize: CGFloat, _ fontName: String, _ width: CGFloat) -> CGFloat

    /// The page with the words on it, and whether anything already there
    /// moved down to make room.
    struct Result {
        var items: [CanvasItem]
        var slid: Bool
    }

    static func land(
        _ additions: [TextAddition], on items: [CanvasItem], handles: [String: CanvasItem.ID],
        pageWidth: CGFloat, measure: @escaping Measure
    ) -> Result {
        var page = Page(items: items, pageWidth: pageWidth, measure: measure)
        for addition in additions {
            if addition.role == .title {
                page.landTitle(addition.text)
            } else if let handle = addition.below, let anchor = handles[handle], page.has(anchor) {
                page.land(addition, under: anchor)
            } else {
                // No element named, or one that is gone by now.
                page.landWhereTheTextToolWould(addition)
            }
        }
        return Result(items: page.items, slid: page.slid)
    }

    /// The result sheet's lines, in the app's voice (as the edit receipts).
    static func receipt(for additions: [TextAddition], slid: Bool) -> MiraReceipt {
        MiraReceipt(
            changed: additions.allSatisfy { $0.role == .title }
                ? String(appCopy: "Added a title.") : String(appCopy: "Added a few words."),
            kept: slid
                ? String(appCopy: "Moved things below down to make room.")
                : String(appCopy: "Everything else stayed put.")
        )
    }
}

private struct Page {
    var items: [CanvasItem]
    let pageWidth: CGFloat
    let measure: MiraWordsLanding.Measure
    var slid = false
    /// Per anchor, the last words put under it this turn: the next go below.
    private var lastUnder: [CanvasItem.ID: CanvasItem.ID] = [:]

    /// The gap between an element and the words under it.
    private static let gap: CGFloat = 12
    /// Words under an element stay this far inside the page's sides.
    private static let margin: CGFloat = 24

    init(items: [CanvasItem], pageWidth: CGFloat, measure: @escaping MiraWordsLanding.Measure) {
        self.items = items
        self.pageWidth = pageWidth
        self.measure = measure
    }

    func has(_ id: CanvasItem.ID) -> Bool { items.contains { $0.id == id } }

    /// `landTitle`'s geometry, unchanged: the box sized to its words (two
    /// lines run taller than one), 14 above the old top; when the headroom
    /// cannot fit it, everything slides down so its top is at 36.
    mutating func landTitle(_ title: String) {
        let boxHeight = max(60, Memory.estimatedTextHeight(title, pointSize: 30, width: 270))
        let currentTop = items.map(Self.top).min() ?? (50 + boxHeight)
        let titleY = currentTop - 14 - boxHeight / 2
        let overflow = max(0, 36 - (titleY - boxHeight / 2))
        if overflow > 0, !items.isEmpty {
            for index in items.indices { items[index].position.y += overflow }
            slid = true
        }
        append(title, role: .title, center: CGPoint(x: 150, y: titleY + overflow),
               size: CGSize(width: 270, height: boxHeight))
    }

    mutating func land(_ addition: TextAddition, under anchorID: CanvasItem.ID) {
        guard let anchor = items.first(where: { $0.id == anchorID }) else { return }
        let reference = lastUnder[anchorID].flatMap { id in items.first { $0.id == id } } ?? anchor
        let width = min(max(anchor.size.width, NewTextBlock.width), pageWidth - 2 * Self.margin)
        let height = measured(addition.text, addition.role, width: width)
        let left = min(max(anchor.position.x - width / 2, Self.margin), pageWidth - Self.margin - width)
        let line = Self.bottom(reference)
        let box = CGRect(x: left, y: line + Self.gap, width: width, height: height)
        // Everything at or below the line moves together, by what the
        // element in the words' way needs to clear them.
        let below = items.indices.filter {
            items[$0].id != reference.id && items[$0].id != anchor.id && Self.top(items[$0]) >= line - 0.5
        }
        let needed = below
            .filter { Self.left(items[$0]) < box.maxX && Self.right(items[$0]) > box.minX }
            .map { box.maxY + Self.gap - Self.top(items[$0]) }
            .max() ?? 0
        if needed > 0 {
            for index in below { items[index].position.y += needed }
            slid = true
        }
        lastUnder[anchorID] = append(addition.text, role: addition.role,
                                     center: CGPoint(x: box.midX, y: box.midY), size: box.size)
    }

    mutating func landWhereTheTextToolWould(_ addition: TextAddition) {
        let width = NewTextBlock.width
        let height = measured(addition.text, addition.role, width: width)
        // The Text tool's spot is for a block with no words yet.
        let empty = measured("", addition.role, width: width)
        let spot = ElementSpot.text(size: CGSize(width: width, height: empty),
                                    below: ElementSpot.contentBottom(of: items))
        let top = spot.y - empty / 2
        append(addition.text, role: addition.role,
               center: CGPoint(x: spot.x, y: min(top + height / 2, ElementSpot.lowest)),
               size: CGSize(width: width, height: height))
    }

    private func measured(_ text: String, _ role: TextAddition.Role, width: CGFloat) -> CGFloat {
        max(36, measure(text, role.pointSize, role.fontName, width))
    }

    @discardableResult
    private mutating func append(_ text: String, role: TextAddition.Role, center: CGPoint,
                                 size: CGSize) -> CanvasItem.ID {
        let block = TextBlock(text: text, pointSize: role.pointSize, colorName: role.colorName,
                              fontName: role.fontName)
        let item = CanvasItem(content: .text(block), position: center, size: size,
                              zIndex: (items.map(\.zIndex).max() ?? 0) + 1)
        items.append(item)
        return item.id
    }

    private static func top(_ item: CanvasItem) -> CGFloat { item.position.y - item.size.height / 2 }
    private static func bottom(_ item: CanvasItem) -> CGFloat { item.position.y + item.size.height / 2 }
    private static func left(_ item: CanvasItem) -> CGFloat { item.position.x - item.size.width / 2 }
    private static func right(_ item: CanvasItem) -> CGFloat { item.position.x + item.size.width / 2 }
}
