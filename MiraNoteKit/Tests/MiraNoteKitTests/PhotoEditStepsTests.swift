import XCTest
@testable import MiraNoteKit

/// #314: the photos an Add placed open in the photo editor one at a time,
/// in pick order, after the last queued pick has landed.
final class PhotoEditStepsTests: XCTestCase {
    private let one = UUID(), two = UUID(), three = UUID()

    func testNoPhotosIsNoWalk() {
        XCTAssertNil(PhotoEditSteps([]))
    }

    func testOnePhotoShowsNoPosition() throws {
        let steps = try XCTUnwrap(PhotoEditSteps([one]))
        XCTAssertEqual(steps.current, one)
        XCTAssertEqual(steps.position, 1)
        XCTAssertEqual(steps.count, 1)
        XCTAssertFalse(steps.showsPosition, "a single photo is not a walk to count")
    }

    func testDoneWalksThePicksInOrderThenEnds() throws {
        var steps = try XCTUnwrap(PhotoEditSteps([one, two, three]))
        XCTAssertTrue(steps.showsPosition)
        XCTAssertEqual(steps.current, one)
        XCTAssertEqual(steps.position, 1)

        XCTAssertEqual(steps.moveOn { _ in true }, two)
        XCTAssertEqual(steps.current, two)
        XCTAssertEqual(steps.position, 2)
        XCTAssertEqual(steps.moveOn { _ in true }, three)
        XCTAssertEqual(steps.position, 3)
        XCTAssertNil(steps.moveOn { _ in true }, "the last photo closes the editor")
        XCTAssertEqual(steps.current, three, "the walk stays on its last photo")
    }

    /// A photo no longer on the page (cut out into a sticker, taken back)
    /// is passed over, and its place still counts.
    func testAPhotoGoneFromThePageIsPassedOver() throws {
        var steps = try XCTUnwrap(PhotoEditSteps([one, two, three]))
        XCTAssertEqual(steps.moveOn { $0 != two }, three)
        XCTAssertEqual(steps.position, 3)

        var none = try XCTUnwrap(PhotoEditSteps([one, two, three]))
        XCTAssertNil(none.moveOn { $0 == one }, "only photos after the current one are next")
        XCTAssertEqual(none.current, one)
    }

    /// #236: the editor waits for the system picks queued behind an Add,
    /// then walks all of them in the order they landed.
    func testQueuedPicksLandBeforeTheWalkStarts() throws {
        var landed = LandedPhotos()
        XCTAssertNil(landed.landed([one, two], moreQueued: true), "a pick is still queued")
        let steps = try XCTUnwrap(landed.landed([three], moreQueued: false))
        XCTAssertEqual(steps.photos, [one, two, three])
        XCTAssertEqual(steps.current, one, "on the Add's first pick, not the queued one")
        XCTAssertEqual(landed.photos, [], "the next Add starts over")
    }

    func testALeftVisitOpensNothingGathered() {
        var landed = LandedPhotos()
        XCTAssertNil(landed.landed([one], moreQueued: true))
        landed.reset()
        XCTAssertEqual(landed.landed([two], moreQueued: false)?.photos, [two])
        XCTAssertNil(landed.landed([], moreQueued: false), "nothing landed: no walk")
    }
}
