import MiraNoteKit
import XCTest
@testable import MiraNote

/// Home's page pictures (#354): drawn off the view body, and a photo that
/// is not there is looked for once, not on every pass.
@MainActor
final class HomePicturesTests: XCTestCase {
    func testAMissingPhotoFallsBackToThePageOnce() async throws {
        let missing = ImageRef(displayName: "gone", fileName: "no-such-photo-\(UUID().uuidString).jpg")
        let page = Memory(title: "A trip", items: [CanvasItem(content: .image(missing), position: CGPoint(x: 180, y: 200))])
        XCTAssertNil(HomePictures.cached(page, photo: true), "nothing drawn yet")

        let draws = RenderCounters.homePictureDraws
        let first = await HomePictures.draw(page, photo: true)
        let picture = try XCTUnwrap(first)
        XCTAssertFalse(picture.isPhoto, "the page's top stands in for the missing photo")
        XCTAssertEqual(RenderCounters.homePictureDraws, draws + 1)

        let second = await HomePictures.draw(page, photo: true)
        let again = try XCTUnwrap(second)
        XCTAssertFalse(again.isPhoto)
        XCTAssertEqual(RenderCounters.homePictureDraws, draws + 1, "the missing photo is remembered")
        XCTAssertNotNil(HomePictures.cached(page, photo: true))

        var changed = page
        changed.title = "A longer trip"
        XCTAssertNil(HomePictures.cached(changed, photo: true), "a changed page is drawn again")
    }
}
