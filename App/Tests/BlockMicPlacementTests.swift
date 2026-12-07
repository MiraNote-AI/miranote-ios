import XCTest
@testable import MiraNote

/// Where the block mic at rest sits (#292): beside the block being written,
/// never over it -- on its trailing edge, on its leading edge when the
/// screen leaves no room there, and above (or below) a block as wide as
/// the screen. Frames as an iPhone 17 Pro measures them with the keyboard
/// up; a new block is 230 wide on the page, 247 on the screen.
@MainActor
final class BlockMicPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 402, height: 874)
    private let toolsTop: CGFloat = 480

    private func spot(_ block: CGRect) -> CGPoint {
        CanvasScene.restingMicSpot(on: block, in: screen, above: toolsTop)
    }

    /// The mic as drawn, a 34 pt disc, and its 44 pt touch target.
    private func disc(_ spot: CGPoint) -> CGRect { CGRect(x: spot.x - 17, y: spot.y - 17, width: 34, height: 34) }
    private func target(_ spot: CGPoint) -> CGRect { CGRect(x: spot.x - 22, y: spot.y - 22, width: 44, height: 44) }

    /// The block's words, inside its 12 pt insets at the page's scale.
    private func words(_ block: CGRect) -> CGRect { block.insetBy(dx: 12.9, dy: 12.9) }

    func testAnOrdinaryBlockHasItsMicHalfwayDownItsTrailingEdge() {
        let block = CGRect(x: 77.7, y: 224, width: 246.6, height: 48.3)
        let mic = spot(block)
        XCTAssertEqual(mic.x, block.maxX + 6, accuracy: 0.01, "on the dashed frame, 6 outside the block")
        XCTAssertEqual(mic.y, block.midY, accuracy: 0.01)
        XCTAssertFalse(disc(mic).intersects(words(block)))
    }

    /// The review's probe: a block dragged until it runs 22 pt past the
    /// screen's right edge. The mic used to be clamped back over it.
    func testABlockAtTheRightEdgeHasItsMicOnItsLeadingEdge() {
        let block = CGRect(x: 190.2, y: 236.1, width: 247.2, height: 48.3)
        let mic = spot(block)
        XCTAssertEqual(mic.x, block.minX - 6, accuracy: 0.01, "on the dashed frame's other side")
        XCTAssertEqual(mic.y, block.midY, accuracy: 0.01)
        XCTAssertFalse(disc(mic).intersects(words(block)), "\(mic) over \(block)")
        XCTAssertTrue(screen.contains(target(mic)))
    }

    func testABlockAsWideAsTheScreenHasItsMicAboveItsTrailingCorner() {
        let block = CGRect(x: -8, y: 236.1, width: 418, height: 48.3)
        let mic = spot(block)
        XCTAssertFalse(target(mic).intersects(block), "\(mic) over \(block)")
        XCTAssertLessThanOrEqual(target(mic).maxY, block.minY, "above the block")
        XCTAssertEqual(mic.x, screen.width - 30, accuracy: 0.01, "toward its trailing corner, 8 inside the screen")
        XCTAssertTrue(screen.contains(target(mic)))
    }

    /// The page's top leaves no room above (the header's band): just below
    /// the block's bottom trailing corner.
    func testAWideBlockAtThePagesTopHasItsMicBelowIt() {
        let block = CGRect(x: -8, y: 96, width: 418, height: 48.3)
        let mic = spot(block)
        XCTAssertFalse(target(mic).intersects(block), "\(mic) over \(block)")
        XCTAssertGreaterThanOrEqual(target(mic).minY, block.maxY, "below the block")
        XCTAssertLessThanOrEqual(target(mic).maxY, toolsTop, "above the text tools")
    }
}
