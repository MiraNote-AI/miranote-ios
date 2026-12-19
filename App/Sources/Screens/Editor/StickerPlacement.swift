import MiraNoteKit
import SwiftUI

// `StickerSpot`, the free spot a made sticker hops to, is in MiraNoteKit
// (ElementSpot.swift): a merge of a page made together places with it too
// (ios #340).

/// The sticker in flight from the sheet to the page (global points).
struct Flight {
    let image: UIImage
    var x: CGFloat
    var y: CGFloat
    var side: CGFloat
}

/// The sticker the panel's Add just placed: it settles and is announced.
struct Landing: Equatable {
    let itemID: CanvasItem.ID
}

/// The landing sticker arrives 8 % large from its hop and springs to size.
struct Settle: ViewModifier {
    let active: Bool
    @State private var settled = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(active && !settled ? 1.08 : 1)
            .onAppear {
                guard active else { return }
                withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) { settled = true }
            }
    }
}
