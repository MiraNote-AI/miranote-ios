import MiraNoteKit
import SwiftUI

/// Non-interactive rendering of canvas elements, shared by journal covers,
/// reading mode, and the export image. Geometry matches the editor's
/// center-based model; `showsSound` lets the export hide markers (audio
/// cannot ride a PNG -- v2.1).
struct StaticPageView: View {
    let memory: Memory
    /// The width the editor laid the page out against.
    var designWidth: CGFloat = MiraNoteConfig.pageWidth
    var showsSound = true
    var soundStore = SoundFileStore()
    var player: SoundPlayer?
    /// A shared page's "Who added what" (ios #319): element id to the
    /// name tagged at its top left; nil draws no tags.
    var authorTags: [CanvasItem.ID: String]?

    /// The page's drawn height: its lowest element plus a margin, at least
    /// one screenful.
    static func contentHeight(of memory: Memory) -> CGFloat {
        let bottom = laidOut(memory).map { $0.position.y + $0.size.height / 2 }.max() ?? 0
        return max(620, bottom + 120)
    }

    /// The page's elements as drawn: a text box saved shorter than its text
    /// now measures (pages saved under the old 6 pt padding, which only the
    /// editor re-measures) grows down to fit, top fixed, as the editor
    /// would grow it, and pushes the elements below it down by as much.
    /// Taller boxes keep their height.
    static func laidOut(_ memory: Memory) -> [CanvasItem] {
        TextFit.apply(to: memory.items) { item in
            guard case .text(let block) = item.content else { return nil }
            let needed = TextMeasure.blockHeight(
                text: block.text, pointSize: block.pointSize, fontName: block.fontName, width: item.size.width
            )
            return needed > item.size.height + 0.5 ? needed : nil
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PageBackdrop(memory: memory)
            if memory.items.isEmpty {
                metadataFallback
            }
            ForEach(Self.laidOut(memory).sorted { $0.zIndex < $1.zIndex }) { item in
                element(item)
            }
            if let authorTags {
                ForEach(Self.laidOut(memory)) { item in
                    if let name = authorTags[item.id] { authorTag(name, on: item) }
                }
            }
        }
        .frame(width: designWidth, height: Self.contentHeight(of: memory))
    }

    /// Pages without canvas elements (legacy seeds, chat-filed notes) still
    /// read as pages: their archive title and body render in place.
    private var metadataFallback: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !memory.title.isEmpty {
                Text(memory.title)
                    .font(Serif.font(size: 30, weight: 560, optical: 72, scaled: false))
                    .foregroundStyle(PageColor.ink)
            }
            if !memory.body.isEmpty {
                Text(memory.body)
                    .font(.system(size: 15))
                    .foregroundStyle(PageColor.ink)
            }
        }
        .padding(22)
        .frame(width: designWidth, alignment: .topLeading)
    }

    @ViewBuilder private func element(_ item: CanvasItem) -> some View {
        if showsSound || !isSound(item) {
            StaticElementView(item: item, soundStore: soundStore, player: player)
                .frame(width: item.size.width, height: item.size.height)
                .rotationEffect(.degrees(item.rotation))
                .position(item.position)
        }
    }

    /// A small ink tag at the element's top left, over everything.
    private func authorTag(_ name: String, on item: CanvasItem) -> some View {
        Text(verbatim: name)
            .font(PageSans.font(size: 11, weight: 700))
            .foregroundStyle(PageColor.onInk)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(PageColor.ink.opacity(0.82)))
            .fixedSize()
            .frame(width: item.size.width, height: item.size.height, alignment: .topLeading)
            .position(item.position)
            .accessibilityIdentifier("reading.authorTag")
    }

    private func isSound(_ item: CanvasItem) -> Bool {
        if case .sound = item.content { return true }
        return false
    }
}

/// One element, statically. Sound markers stay tappable when a player is
/// provided (reading mode); covers and exports pass none.
struct StaticElementView: View {
    let item: CanvasItem
    var imageStore = ImageFileStore()
    var soundStore = SoundFileStore()
    var player: SoundPlayer?

    var body: some View {
        switch item.content {
        case .text(let block):
            Text(block.text)
                .font(TextFace.font(for: block))
                .lineSpacing(TextFace.lineSpacing(for: block))
                .foregroundStyle(Palette.color(named: block.colorName))
                .multilineTextAlignment(block.alignment.textAlignment)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: block.alignment.frameAlignment)
                .padding(TextFace.inset)
                .textBlockBackground(block)
        case .image(let ref):
            if let image = CanvasImageCache.image(
                fileName: ref.fileName, filterName: ref.filterName, store: imageStore
            ) {
                // Same trap as the editor: fill must be pinned to the box
                // and clipped, or portrait photos flood their neighbors.
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: item.size.width, height: item.size.height)
                    .clipped()
                    .photoFrame(ref.frameName)
                    // The photo's pixels, not the placeholder (UI tests).
                    .accessibilityIdentifier("reading.photo")
            } else {
                GradientPlaceholder(tint: Palette.tan, onPage: true)
            }
        case .sticker(let sticker):
            if let image = CanvasImageCache.image(
                fileName: sticker.fileName, filterName: "", store: imageStore
            ) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                StickerBlob(
                    symbol: sticker.symbolName,
                    label: sticker.prompt,
                    size: min(item.size.width, item.size.height)
                )
            }
        case .sound(let clip):
            soundMarker(clip)
        }
    }

    @ViewBuilder private func soundMarker(_ clip: SoundClip) -> some View {
        HStack(spacing: 8) {
            Button {
                player?.toggle(clip: clip, store: soundStore)
            } label: {
                Image(systemName: player?.playingID == clip.id ? "stop.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PageColor.onInk)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(PageColor.forest))
                    .symbolEffect(.variableColor.iterative, isActive: player?.playingID == clip.id)
            }
            .buttonStyle(.plain)
            .disabled(player == nil)
            .accessibilityIdentifier("reading.sound.play")

            Text(clip.note.isEmpty ? CanvasElementView.timestamp(clip.duration) : clip.note)
                .font(PageSans.font(size: 13, weight: 500))
                .foregroundStyle(PageColor.ink)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(PageColor.onInk.opacity(0.9))
                        .overlay(Capsule().strokeBorder(PageColor.hairline, lineWidth: Metrics.hairline))
                )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The little page thumbnail on the journal grid: the top of the page,
/// scaled down -- covers are first-screen crops (v2.1).
struct PageCoverView: View {
    let memory: Memory
    var coverWidth: CGFloat = 160
    var coverHeight: CGFloat = 200

    private let designWidth: CGFloat = MiraNoteConfig.pageWidth

    var body: some View {
        let scale = coverWidth / designWidth
        // The scaled page rides in an overlay so its fixed design-size frame
        // never inflates the cover's layout (scaleEffect is visual only --
        // done naively the oversized invisible child overlaps neighboring
        // covers and breaks their hit testing).
        Color.clear
            .frame(width: coverWidth, height: coverHeight)
            .overlay(alignment: .topLeading) {
                StaticPageView(memory: memory, designWidth: designWidth, showsSound: true)
                    .scaleEffect(scale, anchor: .topLeading)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Palette.hairline, lineWidth: Metrics.hairline)
            )
            .allowsHitTesting(false)
    }
}
