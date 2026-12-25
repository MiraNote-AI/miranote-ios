import MiraNoteKit
import SwiftUI

/// The bottom tool bar's five tools (2026-10-07 handoff). Sticker is a tool
/// of its own -- AI stickers and saved favorites live there, not in Image.
enum EditorMode: String, CaseIterable, Identifiable {
    case background, layout, voice, text, image, sticker

    var id: String { rawValue }

    var title: String {
        switch self {
        case .background: return String(appCopy: "Background")
        case .layout: return String(appCopy: "Layout")
        // A sound kept on the page; the mic glyph is dictation's (Q4A).
        case .voice: return String(appCopy: "Voice note")
        case .text: return String(appCopy: "Text")
        case .image: return String(appCopy: "Image")
        case .sticker: return String(appCopy: "Sticker")
        }
    }

    /// The handoff's tool-bar glyph, a template vector in Assets.xcassets.
    var iconAsset: String { "tool.\(rawValue)" }
}

extension View {
    /// Warm-paper full-bleed background, locked to the light appearance the
    /// Flow 7 design assumes -- or the theme's background and scheme (dark
    /// on Forest, for a light status bar).
    func screenBackground() -> some View {
        modifier(ScreenBackground())
    }
}

private struct ScreenBackground: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .background(theme.background.ignoresSafeArea())
            .preferredColorScheme(theme.colorScheme)
    }
}

/// A soft warm gradient blob used to stand in for a photo, matching the
/// gradient placeholders the Figma frames use.
struct GradientPlaceholder: View {
    var tint: Color = Palette.tan
    var corner: CGFloat = Metrics.imageCorner
    /// On a page it keeps the page's colors (`PageColor`).
    var onPage = false

    private var fill: Color { onPage ? PageColor.cardFill : Palette.cardFill }

    var body: some View {
        RoundedRectangle(cornerRadius: corner)
            .fill(fill)
            .overlay {
                RoundedRectangle(cornerRadius: corner)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.55), fill.opacity(0.1)],
                            startPoint: .bottomTrailing,
                            endPoint: .topLeading
                        )
                    )
                    .blendMode(.multiply)
            }
            .overlay(alignment: .bottomLeading) {
                Circle()
                    .fill((onPage ? PageColor.onInk : Palette.onInk).opacity(0.35))
                    .frame(width: 70, height: 70)
                    .blur(radius: 26)
                    .padding(28)
            }
            .overlay {
                // A quiet glyph so a missing photo reads as "a photo goes
                // here", not as a broken block. Scales with the slot.
                GeometryReader { proxy in
                    let side = min(proxy.size.width, proxy.size.height)
                    Image(systemName: "photo")
                        .font(.system(size: max(12, min(26, side * 0.2)), weight: .light))
                        .foregroundStyle(Palette.taupe.opacity(0.45))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .accessibilityIdentifier("image.placeholder")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner))
    }
}
