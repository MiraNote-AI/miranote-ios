import CoreGraphics
import Foundation

/// The canvas page a trigger's button opens (handoff 7.8): from the top,
/// the fact line at 30 pt (the largest, topmost text, so the saved page's
/// title is the fact line), the photos as the ending grid laid them out
/// (the peak in the big cell), the detail line in the ending's detail
/// font (none when empty), and the question at 17 pt in the body face.
/// Real text, so a page saved untouched keeps the fact and detail lines;
/// the question is a prompt (`TriggerDraft.prompts`), filed only once the
/// writer has put words on the page (user decisions 2026-11-01, 11-04).
/// A life fragment's page is dated its shooting day; a repeat theme's, the
/// day the page is made (spec 6.9).
public enum TriggerDraftBuilder {
    public static let margin: CGFloat = 20
    static let top: CGFloat = 24
    static let factHeight: CGFloat = 56
    static let gap: CGFloat = 16
    static let detailSize: CGFloat = 22
    static let questionSize: CGFloat = 17

    /// - Parameters:
    ///   - imageFiles: photo id ("P1") -> its `ImageFileStore` file name;
    ///     a photo without one is left out.
    ///   - detailFont: the ending's detail face (a `TextBlock.fontName`).
    ///   - now: when the page is made: a repeat theme's page date.
    public static func build(memory: TriggerMemory, imageFiles: [String: String], detailFont: String,
                             now: Date = Date()) -> Memory {
        draft(memory: memory, imageFiles: imageFiles, detailFont: detailFont, now: now).page
    }

    /// `build`'s page with its prompt: the question's item and words.
    public static func draft(memory: TriggerMemory, imageFiles: [String: String],
                             detailFont: String, now: Date = Date()) -> TriggerDraft {
        let width = MiraNoteConfig.pageWidth - 2 * margin
        var items: [CanvasItem] = []
        var zIndex = 0
        func addText(_ block: TextBlock, top: CGFloat, height: CGFloat) {
            items.append(CanvasItem(content: .text(block), position: CGPoint(x: MiraNoteConfig.pageWidth / 2,
                                                                              y: top + height / 2),
                                    size: CGSize(width: width, height: height), zIndex: zIndex))
            zIndex += 1
        }

        addText(TextBlock(text: memory.ending.factLine, pointSize: 30), top: top, height: factHeight)

        let photos = memory.storyPhotos.filter { imageFiles[$0.id] != nil }
        let gridTop = top + factHeight + gap / 2
        let grid = TriggerGridLayout(photoCount: max(1, photos.count), width: width)
        for (index, photo) in photos.enumerated() {
            guard let file = imageFiles[photo.id] else { continue }
            let cell = index == 0 || index > grid.small.count ? grid.big : grid.small[index - 1]
            let frame = cell.offsetBy(dx: margin, dy: gridTop)
            let ref = ImageRef(displayName: "Photo \(photo.id)", fileName: file, summary: memory.facts[photo.id] ?? "")
            items.append(CanvasItem(content: .image(ref), position: CGPoint(x: frame.midX, y: frame.midY),
                                    size: frame.size, zIndex: zIndex))
            zIndex += 1
        }

        var next = gridTop + grid.size.height + gap
        if !memory.ending.detail.isEmpty {
            let height = textHeight(memory.ending.detail, size: detailSize, width: width)
            addText(TextBlock(text: memory.ending.detail, pointSize: detailSize, fontName: detailFont),
                    top: next, height: height)
            next += height + gap / 2
        }
        addText(TextBlock(text: memory.ending.question, pointSize: questionSize), top: next,
                height: textHeight(memory.ending.question, size: questionSize, width: width))
        let question = items[items.count - 1].id

        // Unsaved, as Start's page is: its first Save makes it a star (#257).
        return TriggerDraft(
            page: Memory(title: memory.ending.factLine, memoryDate: memory.isRepeat ? now : shootingDay(memory),
                         items: items, pageColorName: Memory.newPageColor, isDraft: true),
            prompts: [question: memory.ending.question]
        )
    }

    /// A generous box for `text`: the canvas measures and fits text itself;
    /// this only keeps the blocks from overlapping on arrival.
    static func textHeight(_ text: String, size: CGFloat, width: CGFloat) -> CGFloat {
        let perLine = max(1, Int((width - 24) / size))
        let lines = max(1, Int(ceil(Double(text.count) / Double(perLine))))
        return CGFloat(lines) * size * 30 / 21 + 28
    }

    /// Noon of the memory's day, in the phone's calendar.
    static func shootingDay(_ memory: TriggerMemory) -> Date {
        let parts = memory.date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return memory.peak?.takenAt ?? .now }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
            ?? memory.peak?.takenAt ?? .now
    }
}

/// A trigger's canvas page and the text on it that only prompts: item id
/// -> its words as given (`CanvasViewModel(memory:prompts:)`).
public struct TriggerDraft: Sendable {
    public let page: Memory
    public let prompts: [CanvasItem.ID: String]
}
