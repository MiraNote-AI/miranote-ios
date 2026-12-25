import CoreText
import MiraNoteKit
import SwiftUI
import UIKit

/// Settings > Text size: the app's own type -- its chrome -- is set at
/// `AppSettings.textScale` times the size each call site asks for. A page's
/// content (text blocks, titles and markers drawn on the canvas, the reading
/// view's page, exports) keeps its own point sizes: it asks with
/// `scaled: false` (see `TextFace`). SF Symbol glyphs keep their sizes.
enum TextScale {
    /// Read inside a view's body, it also redraws that view when the
    /// setting changes (`AppSettings` is observable), so the whole app
    /// follows the slider at once.
    static var current: CGFloat { CGFloat(AppSettings.shared.textScale) }

    static func scaled(_ size: CGFloat) -> CGFloat {
        size * current
    }
}

/// Fraunces -- the bundled variable serif that carries the Flow 7 identity.
/// Weight and optical size are pinned through CoreText variation axes so a
/// single font file covers every display cut. If the face is not registered
/// (e.g. a stripped build), it falls back to the system serif ("New York").
enum Serif {
    private static let familyName = "Fraunces"
    private static let weightAxis = 0x77676874   // 'wght'
    private static let opticalAxis = 0x6F70737A  // 'opsz'

    private static let isAvailable = UIFont.familyNames.contains(familyName)

    static func font(size: CGFloat, weight: CGFloat, optical: CGFloat, scaled: Bool = true) -> Font {
        Font(uiFont(size: size, weight: weight, optical: optical, scaled: scaled))
    }

    /// `scaled` applies the text-size setting (`TextScale`); page content
    /// passes false.
    static func uiFont(size: CGFloat, weight: CGFloat, optical: CGFloat, scaled: Bool = true) -> UIFont {
        let size = scaled ? TextScale.scaled(size) : size
        guard isAvailable else { return systemSerif(size: size, weight: weight) }
        let variations: [Int: CGFloat] = [weightAxis: weight, opticalAxis: optical]
        let variationKey = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: familyName,
            variationKey: variations
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    private static func systemSerif(size: CGFloat, weight: CGFloat) -> UIFont {
        let named: UIFont.Weight
        switch weight {
        case ..<350: named = .light
        case ..<450: named = .regular
        case ..<550: named = .medium
        case ..<650: named = .semibold
        default: named = .bold
        }
        let base = UIFont.systemFont(ofSize: size, weight: named)
        if let serif = base.fontDescriptor.withDesign(.serif) {
            return UIFont(descriptor: serif, size: size)
        }
        return base
    }
}

/// Mulish -- the UI face of the Warm Light restyle (#354), a bundled variable
/// font whose weight is pinned through the 'wght' axis. Falls back to SF Pro
/// at the nearest named weight when the face is not registered.
///
/// The app's layout was set in Josefin Sans, whose line box is 1.0 em
/// (ascender 750, descender 250); Mulish's is 1.255 em (ascender 1005).
/// Mulish is therefore not in `UIAppFonts`: it is registered here from the
/// bundled file with a shorter ascender, so every label, pill and row keeps
/// its height and baseline. Mulish also sets about 2% wider than Josefin at
/// text weights, enough to wrap a paragraph one line longer, so it is drawn
/// at `fit` times the size asked for and its ascender (770) gives that
/// smaller em the full line box: a 15 pt label is 15 pt tall, as wide as
/// it was, and its caps sit within 0.3 pt of where they did.
enum Sans {
    private static let familyName = "Mulish"
    private static let weightAxis = 0x77676874   // 'wght'
    /// Mulish's em against Josefin's; the line box (ascender 770 plus the
    /// descender 250, in a 1000-unit em) is 1 / `fit` em.
    static let fit: CGFloat = 0.98

    private static let isAvailable: Bool = {
        if let url = Bundle.main.url(forResource: "Mulish", withExtension: "ttf"),
           let data = try? Data(contentsOf: url),
           let provider = CGDataProvider(data: withAscender(770, in: data) as CFData),
           let face = CGFont(provider) {
            CTFontManagerRegisterGraphicsFont(face, nil)
        }
        return UIFont.familyNames.contains(familyName)
    }()

    static func font(size: CGFloat, weight: CGFloat, scaled: Bool = true) -> Font {
        Font(uiFont(size: size, weight: weight, scaled: scaled))
    }

    /// `scaled` applies the text-size setting (`TextScale`); page content
    /// draws in `PageSans`, never here.
    static func uiFont(size: CGFloat, weight: CGFloat, scaled: Bool = true) -> UIFont {
        let size = scaled ? TextScale.scaled(size) : size
        guard isAvailable else { return UIFont.systemFont(ofSize: size, weight: SystemWeight.named(weight)) }
        return VariableFace.font(family: familyName, axes: [weightAxis: weight], size: size * fit)
    }

    /// The font file with the hhea and OS/2 typographic ascenders set to
    /// `ascender` (font units), table checksums kept true. A file too short
    /// for its own table directory (cut off or emptied in a build) comes
    /// back as it is: CGFont refuses it and the UI falls back to SF Pro.
    static func withAscender(_ ascender: Int16, in data: Data) -> Data {
        var bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
        func u32(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 << 8 | UInt32(bytes[at + $1]) } }
        func put16(_ value: Int16, at: Int) {
            bytes[at] = UInt8(truncatingIfNeeded: value >> 8)
            bytes[at + 1] = UInt8(truncatingIfNeeded: value)
        }
        guard bytes.count >= 12, bytes.count >= 12 + u16(4) * 16 else { return data }
        for record in (0..<u16(4)).map({ 12 + $0 * 16 }) {
            let tag = String(bytes: bytes[record..<record + 4], encoding: .ascii)
            let offset = Int(u32(record + 8)), length = Int(u32(record + 12))
            guard offset + length <= bytes.count else { return data }
            switch tag {
            case "hhea" where length >= 6: put16(ascender, at: offset + 4)
            case "OS/2" where length >= 70: put16(ascender, at: offset + 68)
            case "hhea", "OS/2": return data
            default: continue
            }
            let sum = stride(from: offset, to: offset + length, by: 4).reduce(UInt32(0)) { total, at in
                total &+ (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(at + $1 < offset + length ? bytes[at + $1] : 0) }
            }
            for index in 0..<4 {
                bytes[record + 4 + index] = UInt8(truncatingIfNeeded: sum >> (24 - 8 * UInt32(index)))
            }
        }
        return Data(bytes)
    }
}

/// Josefin Sans -- the UI face before Warm Light, kept for what a page draws
/// in it: the "Josefin" text face (`TextFace`) and the voice and author
/// markers on a page. Never scaled by the text-size setting.
enum PageSans {
    private static let familyName = "Josefin Sans"
    private static let weightAxis = 0x77676874   // 'wght'

    private static let isAvailable = UIFont.familyNames.contains(familyName)

    static func font(size: CGFloat, weight: CGFloat) -> Font {
        Font(uiFont(size: size, weight: weight))
    }

    static func uiFont(size: CGFloat, weight: CGFloat) -> UIFont {
        guard isAvailable else { return UIFont.systemFont(ofSize: size, weight: SystemWeight.named(weight)) }
        return VariableFace.font(family: familyName, axes: [weightAxis: weight], size: size)
    }
}

/// Cormorant Garamond -- the Warm Light display face (#354): the Home hero.
/// `Serif` (Fraunces) stays: pages draw in it.
enum Display {
    private static let familyName = "Cormorant Garamond"
    private static let weightAxis = 0x77676874   // 'wght'

    private static let isAvailable = UIFont.familyNames.contains(familyName)

    static func font(size: CGFloat, weight: CGFloat) -> Font {
        Font(uiFont(size: size, weight: weight))
    }

    static func uiFont(size: CGFloat, weight: CGFloat) -> UIFont {
        let size = TextScale.scaled(size)
        guard isAvailable else { return Serif.uiFont(size: size, weight: weight, optical: 144, scaled: false) }
        return VariableFace.font(family: familyName, axes: [weightAxis: weight], size: size)
    }
}

/// A bundled variable face at the given axis values.
private enum VariableFace {
    static func font(family: String, axes: [Int: CGFloat], size: CGFloat) -> UIFont {
        let variationKey = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        let descriptor = UIFontDescriptor(fontAttributes: [.family: family, variationKey: axes])
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// SF Pro's nearest named weight to a CSS weight.
private enum SystemWeight {
    static func named(_ weight: CGFloat) -> UIFont.Weight {
        switch weight {
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        default: return .bold
        }
    }
}

/// Semantic type scale. Mulish carries the UI and titles (Warm Light, #354);
/// the home hero is set in `Display` (Theme.hero).
///
/// Sizes follow the iOS-standard scale the owner chose on 2026-10-19 over the
/// handoff's (it read small beside the system keyboard): inputs 17, controls
/// 15-16, body 16, secondary 13, nothing under 12, titles 20-22. The roles
/// below follow it; a few sizes off it remain (14 at call sites, and the
/// home's 24.6 and 26). Each role is read anew so it follows the text-size
/// setting.
extension Font {
    /// Nav pills: SemiBold 15.
    static var miraNav: Font { Sans.font(size: 15, weight: 600) }
    /// The Mira composer's field and placeholder: Medium 17, as iOS inputs.
    static var miraComposer: Font { Sans.font(size: 17, weight: 500) }
    /// The composer's action pill (Go, Apply): Bold 16.
    static var miraComposerAction: Font { Sans.font(size: 16, weight: 700) }

    /// Home dateline (screen 01): Bold 26.
    static var miraDate: Font { Sans.font(size: 26, weight: 700) }
    static var miraPageTitle: Font { Sans.font(size: 22, weight: 700) }
    static var miraScreenTitle: Font { Sans.font(size: 20, weight: 600) }
    static var miraLogo: Font { Sans.font(size: 17, weight: 700) }

    static var miraCardTitle: Font { Sans.font(size: 17, weight: 600) }
    static var miraPill: Font { Sans.font(size: 16, weight: 600) }
    static var miraBody: Font { Sans.font(size: 16, weight: 400) }
    static var miraLabel: Font { Sans.font(size: 15, weight: 500) }
    static var miraCaption: Font { Sans.font(size: 13, weight: 400) }
    static var miraChip: Font { Sans.font(size: 15, weight: 500) }
}
