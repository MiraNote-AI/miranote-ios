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

    /// A cover opening cancels a picture's task: it keeps what it showed.
    func testACancelledDrawKeepsThePictureShown() async throws {
        let shownPage = Memory(title: "Shown")
        let first = await HomePictures.draw(shownPage, photo: false)
        let shown = try XCTUnwrap(first)

        var changed = shownPage
        changed.title = "Changed under the cover"
        let draws = RenderCounters.homePictureDraws
        // Cancelled before it runs: the main actor is held until the await.
        let task = Task { await HomePictures.refresh(changed, photo: false, drawn: shown) }
        task.cancel()
        let held = await task.value
        XCTAssertIdentical(held?.image, shown.image, "the tile does not go blank")
        XCTAssertEqual(RenderCounters.homePictureDraws, draws, "nothing is drawn for a cancelled task")
        XCTAssertNil(HomePictures.cached(changed, photo: false))
    }

    /// A picture that came from the cache is held by its view, so the cache
    /// letting go of it leaves no blank tile.
    func testAnEvictedPictureIsStillShown() async throws {
        let page = Memory(title: "Kept")
        _ = await HomePictures.draw(page, photo: false)
        let fromCache = await HomePictures.refresh(page, photo: false, drawn: nil)
        let held = try XCTUnwrap(fromCache, "a cache hit is held, not only read")

        HomePictures.forgetAll()
        XCTAssertNil(HomePictures.cached(page, photo: false))
        XCTAssertIdentical(HomePictures.shown(page, photo: false, drawn: held)?.image, held.image)
    }
}
