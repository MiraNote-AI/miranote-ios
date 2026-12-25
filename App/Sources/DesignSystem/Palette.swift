import MiraNoteKit
import SwiftUI

/// Warm earthen palette. UI values are Warm Light's (#354; before it,
/// DESIGN_TOKENS.md of the 2026-10-07 design handoff); `taupe`, `tan` and
/// `sage` are older Flow 7 values kept because canvas text blocks persist
/// them by name. What a page draws in chrome colors is held in `PageColor`.
enum Palette {
    static let ink = Color(hex: 0x2B2925)
    /// Labels on ink and on the action fill.
    static let onInk = Color(hex: 0xFFF9F1)
    /// The accent (Warm Light's brick red): the selected tool, selected
    /// chips and toggles, links, Mira's mark and the way-forward labels.
    static let forest = Color(hex: 0xA9483F)
    /// Fill of the active tool in the bottom tool bar.
    static let selectedTool = forest
    /// Fill of the action buttons (Save, Go, Generate, Save to Photos).
    static let action = ink
    /// Fill of an inactive tool in the bottom tool bar.
    static let toolSurface = Color(hex: 0xFFF9F1)
    /// Glyph color of an inactive tool (the handoff's tool-bar SVG stroke).
    static let toolIcon = Color(hex: 0x695C53)
    static let warmWhite = Color.white
    static let taupe = Color(hex: 0x8C8073)
    static let tan = Color(hex: 0xC9B295)
    static let sage = Color(hex: 0x8E8D77)
    static let paper = Color(hex: 0xFFF9F1)
    /// Default page backdrop (mockup, 2026-07-11): dawn peach into dusk plum.
    static let backdropDawn = Color(hex: 0xF0B78E)
    static let backdropDusk = Color(hex: 0x702E4E)
    static let cardFill = Color(hex: 0xF5EBE1)
    static let hairline = Color(hex: 0xD9CBBE)
    /// Warm Light's muted: 6.2:1 on paper, 5.5:1 on `cardFill`.
    static let textSecondary = Color(hex: 0x695C53)
    /// The handoff's muted #878476 as drawn, moved to Warm Light's hue
    /// (3.8:1 on paper; 3.4:1 before): the leading nav label on editor
    /// scenes and the composer placeholder (design fidelity pass, 2026-10-15).
    static let muted = Color(hex: 0x877E76)
    /// A selected Photo Editing tile (screen 27); the sticker style tiles
    /// keep `cardFill` when selected (screen 33).
    static let tileSelected = Color(hex: 0xE3D4C8)

    /// Resolves the palette names persisted on canvas text blocks
    /// (`TextBlock.colorName`). Unknown names fall back to ink.
    ///
    /// Saved words keep the colors they were written in: the four names
    /// whose UI token the redesign moved resolve to their pre-redesign
    /// values here, so a restyle of the app's chrome never repaints a page
    /// (or makes it differ from its earlier exports).
    static func color(named name: String) -> Color {
        switch name {
        case "ink": return Color(hex: 0x201C16)
        case "onInk": return Color(hex: 0xF6F2EA)
        case "forest": return Color(hex: 0x353F2D)
        case "textSecondary": return Color(hex: 0x8B857A)
        case "taupe": return taupe
        case "tan": return tan
        case "sage": return sage
        default:
            // A custom color picked in the editor is stored as "#RRGGBB".
            if name.count == 7, name.hasPrefix("#"), let hex = UInt32(name.dropFirst(), radix: 16) {
                return Color(hex: hex)
            }
            return color(named: "ink")
        }
    }

    /// The text-color row (handoff screens 12-13), in the drawn order;
    /// the custom disc follows them. `hex` is what TextBlock stores;
    /// `name` is what VoiceOver reads. Older blocks keep the colors they
    /// stored -- a hex never repaints.
    static let textSwatches: [(hex: String, name: String)] = [
        ("#24382D", "Forest"), ("#F1EBDD", "Linen"), ("#9B7A70", "Rosewood"),
        ("#74806B", "Sage"), ("#B4826D", "Clay"), ("#8B5662", "Plum"),
        ("#FFFFFF", "White"),
    ]

    /// The text-background row (handoff screen 18): no background (the
    /// first chip, drawn #293322 and read here as "none", outlined), Ink
    /// and Highlight; the custom chip follows them.
    static let textBackgroundSwatches: [(hex: String, name: String)] = [
        ("#171914", "Ink"), ("#B4826D", "Highlight"),
    ]
}

/// The chrome colors a page draws itself in (the voice and author markers,
/// the paper ruling, photo frame shadows, an export's flattened corners),
/// held at their values before Warm Light (#354): a restyle of the app's
/// chrome never repaints a saved page or makes it differ from its exports.
enum PageColor {
    static let ink = Color(hex: 0x201E1C)
    static let onInk = Color(hex: 0xF6F4E8)
    static let forest = Color(hex: 0x293322)
    static let paper = Color(hex: 0xF6F4E8)
    static let cardFill = Color(hex: 0xECE7D8)
    static let hairline = Color(hex: 0xD8D5CA)
    static let textSecondary = Color(hex: 0x5E5C52)
}

extension Color {
    /// Build an opaque sRGB color from a 0xRRGGBB literal.
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }
}
