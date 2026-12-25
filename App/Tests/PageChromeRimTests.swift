import SwiftUI
import XCTest
@testable import MiraNote

/// The rim of the chrome that floats over the page follows what the page
/// wears (#354): the page swatches, sand first, take the darker rim; the
/// gradient, a painting and darker colors keep each part's own light rim.
final class PageChromeRimTests: XCTestCase {
    /// Sand, Paper, Blush, Sage, Sky, Lilac (the Background tool's row).
    private let swatches = ["#F5EBE1", "#F6F4E8", "#F4E0D1", "#D6E3D4", "#D1E0F0", "#E6D9F0"]

    private func contrast(_ lhs: Color, _ rhs: Color) -> CGFloat {
        let (one, two) = (PageChromeRim.luminance(lhs), PageChromeRim.luminance(rhs))
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }

    func testTheLightPageColorsTakeTheDarkerRim() {
        for hex in swatches {
            XCTAssertEqual(PageChromeRim.rim(pageColor: hex, painted: false), PageChromeRim.onLightPage, hex)
        }
    }

    func testTheGradientAPaintingAndDarkerColorsKeepTheirOwnRims() {
        XCTAssertNil(PageChromeRim.rim(pageColor: "", painted: false), "the gradient")
        XCTAssertNil(PageChromeRim.rim(pageColor: "#F5EBE1", painted: true), "a painting over sand")
        // Ink, the text swatches Forest and Plum, and the gradient's tone
        // where the text tools sit.
        for hex in ["#2B2925", "#24382D", "#8B5662", "#B97C74"] {
            XCTAssertNil(PageChromeRim.rim(pageColor: hex, painted: false), hex)
        }
    }

    /// 4:1 on sand and Paper leaves room for a part's own shadow, which
    /// darkens the page below it; every swatch reads 3.5:1 or more.
    func testTheRimReadsWellOnEveryPageSwatch() {
        let rim = PageChromeRim.onLightPage
        XCTAssertGreaterThanOrEqual(contrast(rim, Palette.color(named: "#F5EBE1")), 4, "sand")
        XCTAssertGreaterThanOrEqual(contrast(rim, Palette.color(named: "#F6F4E8")), 4, "Paper")
        for hex in swatches {
            XCTAssertGreaterThanOrEqual(contrast(rim, Palette.color(named: hex)), 3.5, hex)
        }
    }
}
