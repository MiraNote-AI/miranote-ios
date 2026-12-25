import CoreText
import MiraNoteKit
import SwiftUI
import UIKit

/// The app's look for the Appearance setting (handoff 2026-10-24). System is
/// the original Home; Forest (screen 01) and Sunlit Pop (02) redraw Home in
/// their own colors and type. The screens the handoff draws no theme for take
/// only the background, ink, muted text and primary button colors, in
/// the UI face, Mulish (Reading: around the page, never on it); the editor, its tool
/// bar, the composer and Mira chat stay on System. Values are the handoff's
/// `layout.json`.
struct Theme: Equatable {
    let appearance: AppearanceChoice

    var background: Color {
        switch appearance {
        case .system: return Palette.paper
        case .forest: return Color(hex: 0x182A24)
        case .sunlitPop: return Color(hex: 0xFFEDE5)
        }
    }

    /// Titles and primary text on `background`.
    var ink: Color {
        switch appearance {
        case .system: return Palette.ink
        case .forest: return Color(hex: 0xF6EEDC)
        case .sunlitPop: return Color(hex: 0x3E2934)
        }
    }

    /// Secondary text on `background`: System keeps the grey each screen
    /// draws; Forest takes its dateline green (8.4:1), Sunlit Pop its prompt
    /// plum (6.5:1) -- its dateline rose reads 4.4:1, under body text's 4.5.
    func muted(_ systemGrey: Color) -> Color {
        switch appearance {
        case .system: return systemGrey
        case .forest: return Color(hex: 0xB5C6B5)
        case .sunlitPop: return Color(hex: 0x694E60)
        }
    }

    /// Fill of a primary button (the Start button's color).
    var button: Color {
        switch appearance {
        case .system: return Palette.forest
        case .forest: return Color(hex: 0xD1B186)
        case .sunlitPop: return Color(hex: 0xE56E64)
        }
    }

    /// Label of a primary button: System keeps each button's own.
    func onButton(_ systemLabel: Color) -> Color {
        switch appearance {
        case .system: return systemLabel
        case .forest: return Color(hex: 0x17241D)
        case .sunlitPop: return Color(hex: 0xFFF9F3)
        }
    }

    /// Fill of a smaller primary button (a 15-17 pt label, as "+ New
    /// memory") on the theme's background: the theme's own only where its
    /// label reads at AA (4.5:1). Sunlit Pop's white on coral reads 2.98:1
    /// (its ink 4.29:1), so it keeps System's ink; the coral stays on Home's
    /// large Start label, as designed. A button on a light card keeps
    /// System's ink in every theme: a theme fill has almost no edge there.
    var smallButton: Color {
        appearance == .forest ? button : Palette.action
    }

    /// Label of `smallButton`: System keeps each button's own.
    func onSmallButton(_ systemLabel: Color) -> Color {
        appearance == .forest ? onButton(systemLabel) : systemLabel
    }

    /// The status bar and system controls: light content on Forest.
    var colorScheme: ColorScheme {
        appearance == .forest ? .dark : .light
    }

    // MARK: Glass circles (Home's header, the back buttons)

    var circleFill: Color {
        switch appearance {
        case .system: return Color.white.opacity(0.95)
        case .forest: return Color(hex: 0x40584B).opacity(0.82)
        case .sunlitPop: return Color.white.opacity(0.86)
        }
    }

    var circleStroke: Color {
        switch appearance {
        case .system: return Color(hex: 0x48433B).opacity(0.12)
        case .forest: return Color(hex: 0xB5C6B5).opacity(0.24)
        case .sunlitPop: return Color(hex: 0xA65965).opacity(0.24)
        }
    }

    // MARK: The star jar

    /// The jar's glass: the other themes keep the cream-theme glass as
    /// drawn; on Forest's dark green it read milky, so Forest's glass is
    /// tinted from its own muted green and light ink, a faint lift with a
    /// light outline, and the shade at its right edge is the background's
    /// green, which deepens the glass rather than greying it (#243).
    var jarGlass: JarArt.Glass {
        guard appearance == .forest else { return .cream }
        let green = muted(Palette.textSecondary), light = ink
        return JarArt.Glass(
            body: [green.opacity(0.12), light.opacity(0.03), green.opacity(0.07), green.opacity(0.14)],
            rimBack: green.opacity(0.35), outline: green.opacity(0.5), rimEdge: green.opacity(0.45),
            tint: green.opacity(0.04), edge: background.opacity(0.3), foot: light.opacity(0.06),
            rim: light.opacity(0.1))
    }

    // MARK: Home

    /// Home's glyphs: the header circles' icons.
    var homeIcon: Color {
        switch appearance {
        case .system: return Color(hex: 0x635B50)
        case .forest, .sunlitPop: return ink
        }
    }

    /// Home's UI face (Home K, #354): Mulish, or the theme's.
    func homeSans(size: CGFloat, weight: CGFloat) -> Font {
        switch appearance {
        case .system: return Sans.font(size: size, weight: weight)
        case .forest: return ThemeFont.dmSans(size: size, weight: weight)
        case .sunlitPop: return ThemeFont.poppins(size: size, weight: weight)
        }
    }

    /// Home's titles (the latest page, the collection names): Cormorant
    /// Garamond, or the theme's hero face.
    func homeSerif(size: CGFloat, weight: CGFloat) -> Font {
        Font(homeSerifUIFont(size: size, weight: weight))
    }

    /// `homeSerif`'s face, for measuring.
    func homeSerifUIFont(size: CGFloat, weight: CGFloat) -> UIFont {
        switch appearance {
        case .system: return Display.uiFont(size: size, weight: weight)
        case .forest: return ThemeFont.playfairUIFont(size: size)
        case .sunlitPop: return ThemeFont.poppinsUIFont(size: size * 0.8, weight: weight)
        }
    }

    /// A Home text role: face, color and the space between its lines.
    struct HomeText {
        let font: Font
        let color: Color
        var lineSpacing: CGFloat = 0

        /// A theme face at the design's line height (a multiple of its size).
        init(_ face: UIFont, _ color: Color, lineHeight: CGFloat) {
            self.init(font: Font(face), color: color, lineSpacing: face.pointSize * lineHeight - face.lineHeight)
        }

        init(font: Font, color: Color, lineSpacing: CGFloat = 0) {
            self.font = font
            self.color = color
            self.lineSpacing = lineSpacing
        }
    }

    /// The lowercase "miranote" beside the mark.
    var wordmark: HomeText {
        switch appearance {
        case .system: return HomeText(font: Display.font(size: 25, weight: 500), color: Palette.ink)
        case .forest: return HomeText(font: ThemeFont.dmSans(size: 17, weight: 700), color: ink)
        case .sunlitPop: return HomeText(font: ThemeFont.poppins(size: 17, weight: 600), color: ink)
        }
    }

    /// The mark beside the wordmark: the theme's button color.
    var markTint: Color { button }

    /// The two-line hero, left aligned.
    var hero: HomeText {
        switch appearance {
        case .system:
            // Cormorant has no CJK glyphs: Chinese keeps Fraunces, whose own
            // line box is ~7 pt taller than 1769_W05's.
            if AppSettings.shared.language == .simplifiedChinese {
                return HomeText(font: Serif.font(size: 37, weight: 410, optical: 144),
                                color: Palette.ink, lineSpacing: -7)
            }
            // Cormorant Garamond 43 on a 44 pt line (Home K).
            return HomeText(Display.uiFont(size: 43, weight: 500), Palette.ink, lineHeight: 44 / 43)
        case .forest:
            return HomeText(ThemeFont.playfairUIFont(size: 38), Color(hex: 0xF8ECD8), lineHeight: 1.02)
        case .sunlitPop:
            return HomeText(ThemeFont.poppinsUIFont(size: 33, weight: 600), Color(hex: 0x422C39), lineHeight: 1.02)
        }
    }

    var startLabel: Color { onButton(.white) }

    /// The warm shadow under Home's cards and tiles.
    var homeShadow: Color { Color(hex: 0x3C281E) }

    /// The floating Start pill's shadow, warmed toward its red.
    var startShadow: Color { Color(hex: 0x78281E) }

    /// The hairline ring of Home's cards, tiles and ask bar.
    var homeRing: Color { muted(Palette.textSecondary) }

    /// The latest-memory card: a light rose wash.
    var latestCardFill: Color {
        switch appearance {
        case .system: return Color(hex: 0xEBC5B4).opacity(0.42)
        case .forest: return Color(hex: 0x40584B).opacity(0.6)
        case .sunlitPop: return Color(hex: 0xF1C6D1).opacity(0.5)
        }
    }

    /// The "New collection" pill.
    var newCollectionFill: Color {
        appearance == .system ? Palette.cardFill : promptFill
    }

    var promptFont: Font {
        switch appearance {
        case .system: return Sans.font(size: 16, weight: 600)
        case .forest: return ThemeFont.dmSans(size: 16, weight: 500)
        case .sunlitPop: return ThemeFont.poppins(size: 16, weight: 500)
        }
    }

    /// The ask bar, and the latest card's arrow circle.
    var promptFill: Color {
        switch appearance {
        case .system: return .white
        case .forest: return Color(hex: 0x2E4539)
        case .sunlitPop: return Color(hex: 0xFFF9F4)
        }
    }

    var promptIconFill: Color {
        switch appearance {
        case .system: return Color(hex: 0xEBC5B4)
        case .forest: return Color(hex: 0xD1B186)
        case .sunlitPop: return Color(hex: 0xAA77A1)
        }
    }

    /// The ask bar's spark.
    var promptIcon: Color {
        appearance == .system ? Palette.forest : homeIcon
    }

    var promptPlaceholder: Color {
        switch appearance {
        case .system: return Palette.textSecondary
        case .forest: return ink
        case .sunlitPop: return Color(hex: 0x694E60)
        }
    }

    /// An empty collection's tile, cycled by grid position: the design
    /// draws four per theme (left to right, top to bottom).
    func card(_ index: Int) -> HomeTile.Style {
        switch appearance {
        case .system: return HomeTile.Style.cycle(index)
        case .forest:
            let cards: [UInt32] = [0x4C6556, 0x50685E, 0x365A4C, 0x6D594B]
            return HomeTile.Style(card: Color(hex: cards[index % 4]))
        case .sunlitPop:
            let cards: [UInt32] = [0xF1C6D1, 0xD8C5EA, 0xBBDCC8, 0xF7DFAF]
            return HomeTile.Style(card: Color(hex: cards[index % 4]))
        }
    }
}

extension EnvironmentValues {
    /// Set from `AppSettings.appearance` at the app root (`HomeFlow`).
    @Entry var theme = Theme(appearance: .system)
}

/// The theme faces: DM Sans (Forest's UI, a variable font pinned at its
/// 14 pt optical size), Playfair Display Regular (Forest's hero; the default
/// instance of the variable font the Background tool already bundles) and
/// Poppins Medium / SemiBold (Sunlit Pop). All of them are chrome, so they
/// follow the text-size setting (`TextScale`).
enum ThemeFont {
    private static let weightAxis = 0x77676874   // 'wght'
    private static let opticalAxis = 0x6F70737A  // 'opsz'

    static func dmSansUIFont(size: CGFloat, weight: CGFloat) -> UIFont {
        let size = TextScale.scaled(size)
        let variationKey = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: "DM Sans",
            variationKey: [weightAxis: weight, opticalAxis: 14]
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    static func dmSans(size: CGFloat, weight: CGFloat) -> Font {
        Font(dmSansUIFont(size: size, weight: weight))
    }

    static func playfairUIFont(size: CGFloat) -> UIFont {
        let size = TextScale.scaled(size)
        return UIFont(name: "PlayfairDisplay-Regular", size: size) ?? .systemFont(ofSize: size)
    }

    static func poppinsUIFont(size: CGFloat, weight: CGFloat) -> UIFont {
        let size = TextScale.scaled(size)
        let name = weight >= 600 ? "Poppins-SemiBold" : "Poppins-Medium"
        return UIFont(name: name, size: size) ?? .systemFont(ofSize: size)
    }

    static func poppins(size: CGFloat, weight: CGFloat) -> Font {
        Font(poppinsUIFont(size: size, weight: weight))
    }
}
