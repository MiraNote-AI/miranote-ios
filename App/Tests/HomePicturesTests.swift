import MiraNoteKit
import UIKit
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

    /// A shared page's files come down after the page (on opening it, or on
    /// Wi-Fi): its tile, drawn first without the photo, shows the photo on
    /// the next round once the file is on the phone, though the page itself
    /// did not change.
    func testAPhotoThatArrivesLaterIsDrawnOnTheNextRound() async throws {
        let store = ImageFileStore()
        let id = UUID()
        let ref = ImageRef(displayName: "Tram", fileName: "\(id.uuidString).png")
        let page = Memory(title: "Tram 28", items: [
            CanvasItem(content: .image(ref), position: CGPoint(x: 180, y: 250), size: CGSize(width: 260, height: 180))
        ])
        let first = await HomePictures.refresh(page, photo: true, drawn: nil)
        XCTAssertEqual(first?.isPhoto, false, "the page's top while its photo is not here")

        let png = UIGraphicsImageRenderer(size: CGSize(width: 26, height: 18)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 26, height: 18))
        }
        XCTAssertEqual(try store.save(png, id: id), ref.fileName)
        defer { store.delete(fileName: ref.fileName) }

        let second = await HomePictures.refresh(page, photo: true, drawn: first)
        XCTAssertEqual(second?.isPhoto, true, "the photo, once it came down")
        XCTAssertEqual(HomePictures.cached(page, photo: true)?.isPhoto, true, "and kept for the next look")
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
