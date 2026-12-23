import XCTest
@testable import MiraNoteKit

/// Home K (#354): which page the latest-memory card opens and which
/// picture a collection tile shows.
@MainActor
final class HomeShelfTests: XCTestCase {
    private func day(_ offset: Double) -> Date {
        Date(timeIntervalSinceReferenceDate: 800_000_000 + offset * 86_400)
    }

    private func photo(_ name: String, width: CGFloat, height: CGFloat, y: CGFloat = 100) -> CanvasItem {
        CanvasItem(content: .image(ImageRef(displayName: name, fileName: name)),
                   position: CGPoint(x: 180, y: y), size: CGSize(width: width, height: height))
    }

    // MARK: Latest page

    func testLatestIsTheNewestMemoryDateAcrossCollections() {
        let older = Memory(title: "Older", createdAt: day(9), memoryDate: day(1))
        let newest = Memory(title: "Newest", createdAt: day(0), memoryDate: day(5))
        let middle = Memory(title: "Middle", createdAt: day(10), memoryDate: day(3))
        let library = MemoryLibrary(collections: [
            MemoryCollection(title: "Daily Log", memories: [older, middle]),
            MemoryCollection(title: "Travel", memories: [newest])
        ])

        let latest = library.latestPage
        XCTAssertEqual(latest?.memory.title, "Newest", "by memory date, not by when the page was made")
        XCTAssertEqual(latest?.collection.title, "Travel")
    }

    func testNoPagesMeansNoLatest() {
        XCTAssertNil(MemoryLibrary().latestPage)
        XCTAssertNil(MemoryLibrary(collections: [MemoryCollection(title: "Empty")]).latestPage)
    }

    func testAPageInTheBinIsNotTheLatest() {
        let kept = Memory(title: "Kept", memoryDate: day(1))
        let binned = Memory(title: "Binned", memoryDate: day(8))
        let viewModel = HomeViewModel(collections: [MemoryCollection(title: "Log", memories: [kept, binned])])
        viewModel.deleteNote(binned.id, from: viewModel.collections[0].id)

        XCTAssertEqual(viewModel.library.latestPage?.memory.title, "Kept")
    }

    func testSameDateKeepsTheEarlierCollection() {
        let first = Memory(title: "First", memoryDate: day(2))
        let second = Memory(title: "Second", memoryDate: day(2))
        let library = MemoryLibrary(collections: [
            MemoryCollection(title: "A", memories: [first]),
            MemoryCollection(title: "B", memories: [second])
        ])
        XCTAssertEqual(library.latestPage?.memory.title, "First")
    }

    /// A blank page (no items, no title) is never featured; a newer one is
    /// passed over for the newest page that has something on it.
    func testABlankPageIsNotTheLatest() {
        let kept = Memory(title: "Kept", memoryDate: day(1))
        let blank = Memory(title: "  ", memoryDate: day(8), isDraft: true)
        let draft = Memory(memoryDate: day(4), items: [photo("a.jpg", width: 100, height: 100)], isDraft: true)
        let library = MemoryLibrary(collections: [
            MemoryCollection(title: "Log", memories: [kept, blank]),
            MemoryCollection(title: "Drafts", memories: [draft])
        ])
        XCTAssertEqual(library.latestPage?.memory.id, draft.id, "an untitled draft with content is fine")
        XCTAssertTrue(blank.isBlank)
        XCTAssertFalse(draft.isBlank)
        XCTAssertNil(MemoryLibrary(collections: [MemoryCollection(title: "Log", memories: [blank])]).latestPage)
    }

    func testNewestPageOfACollection() {
        let collection = MemoryCollection(title: "Log", memories: [
            Memory(title: "June", memoryDate: day(1)), Memory(title: "July", memoryDate: day(30))
        ])
        XCTAssertEqual(collection.newestPage?.title, "July")
        XCTAssertNil(MemoryCollection(title: "Empty").newestPage)
    }

    // MARK: Tile picture

    func testTilePhotoIsTheLargestPhoto() {
        let page = Memory(items: [
            photo("small.jpg", width: 100, height: 80),
            photo("big.jpg", width: 300, height: 220, y: 400),
            CanvasItem(content: .text(TextBlock(text: "Hi", pointSize: 16, colorName: "ink")),
                       position: .zero, size: CGSize(width: 340, height: 400))
        ])
        XCTAssertEqual(page.tilePhoto?.fileName, "big.jpg")
    }

    func testTilePhotoOfTwoTheSameSizeIsTheHigherOne() {
        let page = Memory(items: [
            photo("lower.jpg", width: 200, height: 150, y: 500),
            photo("higher.jpg", width: 200, height: 150, y: 120)
        ])
        XCTAssertEqual(page.tilePhoto?.fileName, "higher.jpg")
    }

    func testAPageWithoutPhotosDrawsItself() {
        let words = Memory(items: [
            CanvasItem(content: .text(TextBlock(text: "Ramen night", pointSize: 30, colorName: "ink")),
                       position: CGPoint(x: 180, y: 80))
        ])
        XCTAssertNil(words.tilePhoto)
        XCTAssertNil(Memory().tilePhoto)
        XCTAssertNil(Memory(items: [photo("", width: 300, height: 200)]).tilePhoto, "a photo with no file")
    }
}
