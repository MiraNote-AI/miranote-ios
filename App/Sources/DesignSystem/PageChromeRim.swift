import SwiftUI
import UIKit

/// The rim of the white and glass parts that float over the page: the text
/// tools (tray, Back, unselected chips, the Rewrite tray), the "Ask Mira to
/// refine..." box, the block mic's take and the voice marker's "tap to
/// play". Their light rims were drawn for the dawn-to-dusk gradient; on a
/// light page color, sand (a new page's, #354) or Paper, they read 1.1-1.4:1
/// and the parts lose their edge. There they take a darker warm grey, 4.2:1
/// on sand and 4.5:1 on Paper. The gradient, a painting and darker colors
/// keep the rims they were drawn with.
enum PageChromeRim {
    /// The tools tour's secondary grey. Below a part its own shadow darkens
    /// the page, to about 3:1 for `Palette.muted`; this one still reads
    /// 3.4:1 there, and 3.7:1 or more on every page swatch.
    static let onLightPage = Color(hex: 0x776E67)
    /// The smallest width with a whole pixel of rim on a 2x screen wherever
    /// the edge falls: 0.63 pt is 1.3 px and may cover none fully.
    static let width: CGFloat = 1

    /// The rim for a page that wears `pageColor` ("" for the gradient), or
    /// nil for each part's own.
    static func rim(pageColor: String, painted: Bool) -> Color? {
        guard !painted, !pageColor.isEmpty, isLight(pageColor) else { return nil }
        return onLightPage
    }

    /// A WCAG relative luminance of 0.4 or more: past about 0.33 the darker
    /// rim reads more against the page than the light rims do. Every page
    /// swatch is 0.72 or more.
    static func isLight(_ pageColor: String) -> Bool {
        luminance(Palette.color(named: pageColor)) >= 0.4
    }

    static func luminance(_ color: Color) -> CGFloat {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let linear = [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}

extension EnvironmentValues {
    // `@Entry` needs its default written out.
    // swiftlint:disable implicit_optional_initialization
    /// Set by the editor over the page (`PageChromeRim`): the rim its
    /// floating parts take, nil for their own.
    @Entry var overPageRim: Color? = nil
    // swiftlint:enable implicit_optional_initialization
}
