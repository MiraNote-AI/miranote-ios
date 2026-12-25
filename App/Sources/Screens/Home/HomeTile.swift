import MiraNoteKit
import SwiftUI

/// One collection in Home's grid (Home K, #354): a rounded picture of its
/// newest page -- that page's photo, or the page itself cropped to the
/// tile -- with the name and "2 pages · Dec 20" under it. An empty
/// collection is a plain tile in its card color, "No pages here yet."
/// under its name. Drawn again only when what it shows changes.
struct HomeTile: View, Equatable {
    static let height: CGFloat = 132
    static let corner: CGFloat = 20

    /// An empty collection's tile color, cycled by grid position: the drawn
    /// card colors (grey, olive, taupe, tan).
    struct Style: Equatable {
        let card: Color

        static func cycle(_ index: Int) -> Style {
            switch index % 4 {
            case 1: return Style(card: Color(hex: 0x414A32))
            case 2: return Style(card: Color(hex: 0x877E76))
            case 3: return Style(card: Color(hex: 0xC1A47E))
            default: return Style(card: Color(hex: 0x8F7E76))
            }
        }
    }

    let title: String
    let pageCount: Int
    /// The newest page; nil for an empty collection.
    let newest: Memory?
    let style: Style
    /// A cover is over Home: the picture draws nothing new (`HomePicture`).
    let paused: Bool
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
            // Two lines at the larger text sizes rather than cut short.
            HomeTitle(text: title, size: 19)
                .padding(.top, 9)
            // Shrinks before it would lose the date.
            Text(HomeCopy.tileMeta(pages: pageCount, newest: newest?.memoryDate))
                .font(theme.homeSans(size: 12, weight: 600))
                .foregroundStyle(theme.muted(Palette.textSecondary))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 3)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var picture: some View {
        if let newest {
            HomePicture(memory: newest, photo: true, paused: paused)
                .equatable()
        } else {
            Color.clear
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

    static func == (lhs: HomeTile, rhs: HomeTile) -> Bool {
        lhs.title == rhs.title && lhs.pageCount == rhs.pageCount && lhs.newest == rhs.newest
            && lhs.style == rhs.style && lhs.paused == rhs.paused
            && lhs.shared == rhs.shared && lhs.isNew == rhs.isNew
    }
}

/// A Home title in `homeSerif` SemiBold, up to `lines` lines; a word too
/// wide for its column is set smaller to stay whole (`HomeCopy.fittedSize`),
/// and a title too long for its lines shrinks a little before it is cut.
struct HomeTitle: View {
    let text: String
    let size: CGFloat
    var lines = 2

    @Environment(\.theme) private var theme
    @State private var width: CGFloat = 0

    var body: some View {
        let face = theme.homeSerifUIFont(size: size, weight: 600)
        Text(text)
            .font(Font(face.withSize(HomeCopy.fittedSize(text, font: face, width: width))))
            .foregroundStyle(theme.ink)
            .lineLimit(lines)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Home's pictures of pages (#354): a tile's photo, or the top of the
/// page, drawn once into a bitmap and kept by page id with the page as it
/// was drawn. Home shows only these bitmaps: no page is laid out in its
/// body and none of a page's words are in its tree, a change of Home's own
/// (the jar's dresses, a fold) draws no page again, and nothing is drawn
/// or decoded while a cover is over Home or a saved page's star is on its
/// way into the jar (`HomePicture.paused`).
@MainActor
enum HomePictures {
    struct Picture {
        let image: UIImage
        /// The tile's photo, centred; else the page's top, top aligned.
        let isPhoto: Bool
    }

    /// The page's top that is drawn: the latest card's sheet, 150 x 214;
    /// a tile shows less of it.
    static let aspect: CGFloat = 214 / 150
    /// Pixels across: a tile, the widest picture, at 3x.
    nonisolated private static let pixelWidth: CGFloat = 540

    private final class Kept {
        let memory: Memory
        let picture: Picture
        /// The page's files that were not on the phone when it was drawn:
        /// a shared page's photos come down after the page.
        let missing: [String]
        init(memory: Memory, picture: Picture, missing: [String]) {
            self.memory = memory
            self.picture = picture
            self.missing = missing
        }
    }

    private static let kept: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.countLimit = 48
        return cache
    }()

    private static func key(_ id: Memory.ID, photo: Bool) -> NSString {
        "\(id.uuidString)|\(photo)" as NSString
    }

    /// The picture kept for this page as it is now; nil if it was never
    /// drawn or the page changed since.
    static func cached(_ memory: Memory, photo: Bool) -> Picture? {
        guard let entry = kept.object(forKey: key(memory.id, photo: photo)), entry.memory == memory else { return nil }
        return entry.picture
    }

    /// What a picture shows: the one kept for its page as it is now, else
    /// the last one it got (`refresh`), so an entry the cache let go of
    /// (a memory warning, more pages than it keeps) leaves no blank.
    static func shown(_ memory: Memory, photo: Bool, drawn: Picture?) -> Picture? {
        cached(memory, photo: photo) ?? drawn
    }

    /// What a picture holds after its task: the kept one, else a new
    /// drawing; a task cancelled first (a cover opened) keeps what it held.
    /// A kept picture drawn without some of its page's files is drawn again
    /// once one of them is on the phone.
    static func refresh(_ memory: Memory, photo: Bool, drawn: Picture?) async -> Picture? {
        let name = key(memory.id, photo: photo)
        if let entry = kept.object(forKey: name), entry.memory == memory {
            let store = ImageFileStore()
            guard entry.missing.contains(where: { store.exists(fileName: $0) }) else { return entry.picture }
            kept.removeObject(forKey: name)
        }
        return await draw(memory, photo: photo) ?? drawn
    }

    #if DEBUG
    /// Tests: the cache lets go of everything, as on a memory warning.
    static func forgetAll() {
        kept.removeAllObjects()
    }
    #endif

    /// A picture is being drawn: the next one waits a frame.
    private static var drawing = false

    /// Draws and keeps the page's picture, one at a time. `photo`: the
    /// tile's photo, decoded off the main thread; a missing or undecodable
    /// one gives the page's top instead, kept the same way, so it is not
    /// looked for again until the page changes or a missing file comes
    /// down (`refresh`).
    static func draw(_ memory: Memory, photo: Bool) async -> Picture? {
        while drawing {
            do { try await Task.sleep(for: .milliseconds(17)) } catch { return nil }
        }
        if let picture = cached(memory, photo: photo) { return picture }
        guard !Task.isCancelled else { return nil }
        drawing = true
        defer { drawing = false }
        #if DEBUG
        RenderCounters.homePictureDraws += 1
        #endif
        var picture: Picture?
        if photo, let ref = memory.tilePhoto {
            let image = await Task.detached(priority: .userInitiated) {
                CanvasImageCache.image(fileName: ref.fileName, filterName: ref.filterName,
                                       store: ImageFileStore(), maxPixels: pixelWidth)
            }.value
            picture = image.map { Picture(image: $0, isPhoto: true) }
        }
        if picture == nil {
            picture = render(memory).map { Picture(image: $0, isPhoto: false) }
        }
        if let picture {
            // The photo shown needs nothing else; the page's top, all it draws.
            let store = ImageFileStore()
            let missing = picture.isPhoto ? [] : files(memory).filter { !store.exists(fileName: $0) }
            kept.setObject(Kept(memory: memory, picture: picture, missing: missing),
                           forKey: key(memory.id, photo: photo))
        }
        return picture
    }

    /// The files a page's top draws: its photos, stickers and backdrop.
    private static func files(_ memory: Memory) -> [String] {
        let placed = memory.items.compactMap { item -> String? in
            switch item.content {
            case .image(let ref): return ref.fileName
            case .sticker(let sticker): return sticker.fileName
            case .text, .sound: return nil
            }
        }
        return (placed + [memory.backgroundFileName]).filter { !$0.isEmpty }
    }

    private static func render(_ memory: Memory) -> UIImage? {
        let width = MiraNoteConfig.pageWidth
        let renderer = ImageRenderer(content: StaticPageView(memory: memory, designWidth: width, showsSound: false)
            .frame(width: width, height: width * aspect, alignment: .top)
            .clipped())
        renderer.scale = pixelWidth / width
        return renderer.uiImage
    }
}

/// A page's picture on Home: the kept bitmap (`HomePictures`), filling its
/// frame; drawn again only when its page changes. While `paused` (a cover
/// is over Home, or a saved page's star is on its way) it keeps showing
/// what it showed and draws nothing.
struct HomePicture: View, Equatable {
    let memory: Memory
    /// A tile: the page's photo first.
    var photo = false
    let paused: Bool

    @State private var drawn: HomePictures.Picture?

    var body: some View {
        #if DEBUG
        let _ = RenderCounters.homePictureBodies += 1
        #endif
        let picture = HomePictures.shown(memory, photo: photo, drawn: drawn)
        Color.clear
            .overlay(alignment: picture?.isPhoto == true ? .center : .top) {
                if let picture {
                    Image(uiImage: picture.image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: Round(memory: memory, paused: paused)) {
                guard !paused else { return }
                drawn = await HomePictures.refresh(memory, photo: photo, drawn: drawn)
            }
    }

    private struct Round: Equatable {
        let memory: Memory
        let paused: Bool
    }

    static func == (lhs: HomePicture, rhs: HomePicture) -> Bool {
        lhs.memory == rhs.memory && lhs.photo == rhs.photo && lhs.paused == rhs.paused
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
