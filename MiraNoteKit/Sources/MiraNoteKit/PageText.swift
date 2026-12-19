import Foundation

/// The words a page is filed under (v2.1: the visual title IS a text
/// element), as `CanvasViewModel.composedMemory` files them and as a merge
/// of a page made together composes them again (ios #340).
public enum PageText {
    /// The title and body Save files for these elements: the most
    /// prominent text names the page, the rest is its body. A page made
    /// together composes them again after a merge (ios #340).
    public static func composed(of items: [CanvasItem], title: String, body: String,
                                defaultTitle: String = String(appCopy: "New memory"))
        -> (title: String, body: String) {
        let textBlocks: [(block: TextBlock, item: CanvasItem)] = items.compactMap {
            guard case .text(let block) = $0.content,
                  !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (block, $0)
        }
        let titleEntry = textBlocks
            .sorted { lhs, rhs in
                if lhs.block.pointSize != rhs.block.pointSize {
                    return lhs.block.pointSize > rhs.block.pointSize
                }
                return lhs.item.position.y < rhs.item.position.y
            }
            .first
        // No text: keep the archive name (open+close must never rename).
        let fallbackTitle = title.isEmpty ? defaultTitle : title
        let composedTitle = titleEntry.map { String($0.block.text.prefix(48)) } ?? fallbackTitle
        // The title block is the name, not prose -- keep it out of body.
        let bodyBlocks = textBlocks.filter { $0.item.id != titleEntry?.item.id }
        let composedBody = textBlocks.isEmpty
            ? body
            : bodyBlocks
                .sorted { $0.item.position.y < $1.item.position.y }
                .map(\.block.text)
                .joined(separator: "\n\n")
        return (composedTitle, composedBody)
    }
}
