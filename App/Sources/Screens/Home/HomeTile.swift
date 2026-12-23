import MiraNoteKit
import SwiftUI

/// One collection in Home's grid (Home K, #354): a rounded picture of its
/// newest page -- that page's photo, or the page itself cropped to the
/// tile -- with the name and "2 pages · 20 Dec" under it. An empty
/// collection is a plain tile in its card color.
struct HomeTile: View {
    static let height: CGFloat = 132
    static let corner: CGFloat = 20

    /// An empty collection's tile, cycled by grid position.
    struct Style {
        let card: Color
        /// Its copy (Bold 19: WCAG large text, 3:1 on the card).
        var title = Palette.onInk

        /// Accessibility deviation (decided 2026-10-15, as dev had it):
        /// grey and olive keep the drawn card colors under a paper title
        /// (3.5 and 3.4:1), the tan card takes an ink title (7:1).
        static func cycle(_ index: Int) -> Style {
            switch index % 4 {
            case 1: return Style(card: Color(hex: 0x414A32))
            case 2: return Style(card: Color(hex: 0x877E76))
            case 3: return Style(card: Color(hex: 0xC1A47E), title: Palette.ink)
            default: return Style(card: Color(hex: 0x8F7E76))
            }
        }
    }

    let title: String
    let pageCount: Int
    /// The newest page; nil for an empty collection.
    let newest: Memory?
    let style: Style
    /// A shared collection (ios #319): the people mark on the tile, and
    /// the "New" dot while a page changed since the last look.
    var shared = false
    var isNew = false

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .clipShape(RoundedRectangle(cornerRadius: Self.corner))
                .background(
                    RoundedRectangle(cornerRadius: Self.corner)
                        .fill(style.card)
                        .shadow(color: theme.homeShadow.opacity(0.22), radius: 9, y: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Self.corner)
                        .strokeBorder(theme.homeRing.opacity(0.22), lineWidth: 0.5)
                )
                .overlay(alignment: .topTrailing) { sharedMarks }
            Text(title)
                .font(theme.homeSerif(size: 19, weight: 600))
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .padding(.top, 9)
            Text(HomeCopy.tileMeta(pages: pageCount, newest: newest?.memoryDate))
                .font(theme.homeSans(size: 12, weight: 600))
                .foregroundStyle(theme.muted(Palette.textSecondary))
                .lineLimit(1)
                .padding(.top, 3)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var picture: some View {
        if let newest {
            HomePagePicture(memory: newest)
        } else {
            Text("No pages here yet.")
                .font(theme.homeSans(size: 19, weight: 700))
                .foregroundStyle(style.title)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var sharedMarks: some View {
        if shared {
            HStack(spacing: 6) {
                if isNew { NewDot() }
                Image(systemName: "person.2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.92)))
                    .accessibilityHidden(true)
            }
            .padding(8)
        }
    }
}

/// A page's picture on a tile: its photo filling the tile, else the page
/// at the tile's width, its top showing.
struct HomePagePicture: View {
    let memory: Memory

    var body: some View {
        if let photo = memory.tilePhoto,
           let image = CanvasImageCache.image(fileName: photo.fileName, filterName: photo.filterName,
                                              store: ImageFileStore(), maxPixels: CanvasImageCache.displayPixels) {
            Color.clear
                .overlay {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
                .accessibilityHidden(true)
        } else {
            HomePageSheet(memory: memory)
        }
    }
}

/// A page drawn at the width it is given, top aligned and clipped to the
/// frame; it takes no touches (a twin of `PageCoverView`'s drawing).
struct HomePageSheet: View {
    let memory: Memory

    var body: some View {
        GeometryReader { proxy in
            StaticPageView(memory: memory, designWidth: MiraNoteConfig.pageWidth, showsSound: false)
                .scaleEffect(proxy.size.width / MiraNoteConfig.pageWidth, anchor: .topLeading)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A shared page or collection changed since this phone last looked
/// (design.md 1.5): a coral dot, rimmed so it reads on any card.
struct NewDot: View {
    var rim: Color = Palette.onInk

    var body: some View {
        Circle()
            .fill(Color(hex: 0xE56E64))
            .overlay(Circle().strokeBorder(rim, lineWidth: 1.5))
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }
}
