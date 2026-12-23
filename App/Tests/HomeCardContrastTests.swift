import SwiftUI
import UIKit
import XCTest
@testable import MiraNote

/// An empty collection's tile is plain, in its card color (#354): the
/// grey and olive cards keep the design's colors.
final class HomeCardContrastTests: XCTestCase {
    private func hex(_ color: Color) -> Int {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue].reduce(0) { $0 << 8 | Int(($1 * 255).rounded()) }
    }

    func testTheGreyAndOliveCardsKeepTheDesignColors() {
        XCTAssertEqual(hex(HomeTile.Style.cycle(0).card), 0x8F7E76, "grey")
        XCTAssertEqual(hex(HomeTile.Style.cycle(2).card), 0x877E76, "olive")
    }
}
