import XCTest
@testable import MiraNoteKit

/// ios #316 part 2: the editor and the renderers open the journal's file
/// stores; a shared page's files are found there through a read fallback
/// to `Shared/media`, which the journal never deletes from.
@MainActor
final class SharedMediaFallbackTests: XCTestCase {
    private var folder: URL!
    private var shared: URL!
    private var images: ImageFileStore!
    private var sounds: SoundFileStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fallback-\(UUID().uuidString)")
        shared = folder.appendingPathComponent("Shared/media")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        images = ImageFileStore(directory: folder.appendingPathComponent("images"), sharedMedia: shared)
        sounds = SoundFileStore(directory: folder.appendingPathComponent("sounds"), sharedMedia: shared)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func putShared(_ bytes: [UInt8], _ name: String) throws {
        try Data(bytes).write(to: shared.appendingPathComponent(name))
    }

    func testOwnFolderFirstThenSharedMedia() throws {
        let journal = try images.save(Data([1]), id: UUID())
        try putShared([2], "S1.jpg")

        XCTAssertEqual(images.data(forFileName: journal), Data([1]))
        XCTAssertEqual(images.data(forFileName: "S1.jpg"), Data([2]))
        XCTAssertTrue(images.exists(fileName: "S1.jpg"))
        XCTAssertEqual(images.url(forFileName: "S1.jpg").path, shared.appendingPathComponent("S1.jpg").path)
        XCTAssertFalse(images.exists(fileName: "missing.jpg"))
        XCTAssertEqual(images.url(forFileName: "missing.jpg").deletingLastPathComponent().lastPathComponent, "images",
                       "a name in neither folder is the store's own")

        try putShared([3], "S2.m4a")
        XCTAssertTrue(sounds.exists(fileName: "S2.m4a"))
        XCTAssertEqual(try Data(contentsOf: sounds.url(forFileName: "S2.m4a")), Data([3]))
    }

    func testAJournalFileWinsOverASharedOneOfTheSameName() throws {
        let id = UUID()
        let name = try images.save(Data([1]), id: id)
        try putShared([9], name)
        XCTAssertEqual(images.data(forFileName: name), Data([1]))

        let clip = try sounds.save(Data([4]), id: id)
        try putShared([9], clip)
        XCTAssertEqual(try Data(contentsOf: sounds.url(forFileName: clip)), Data([4]))
    }

    func testJournalDeletesNeverTouchSharedMedia() throws {
        try putShared([2], "S1.jpg")
        try putShared([3], "S2.m4a")
        images.delete(fileName: "S1.jpg")
        sounds.delete(fileName: "S2.m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.appendingPathComponent("S1.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.appendingPathComponent("S2.m4a").path))

        // Same name in both: only the journal's goes, and the shared one shows again.
        let name = try images.save(Data([1]), id: UUID())
        try putShared([9], name)
        images.delete(fileName: name)
        XCTAssertEqual(images.data(forFileName: name), Data([9]))
    }

    func testThePurgeOfOldBinPagesLeavesSharedMedia() throws {
        try putShared([2], "S1.jpg")
        try putShared([3], "S2.m4a")
        let page = Memory(title: "Copied", items: [
            CanvasItem(content: .image(ImageRef(displayName: "photo", fileName: "S1.jpg")), position: .zero),
            CanvasItem(content: .sound(SoundClip(duration: 3, fileName: "S2.m4a")), position: .zero)
        ])
        let old = Date.now.addingTimeInterval(-31 * 24 * 3600)
        let binned = TrashedMemory(memory: page, collectionTitle: "Log", deletedAt: old)
        let store = InMemoryCollectionStore(trash: [binned])
        let favorites = StickerFavoritesStore(url: folder.appendingPathComponent("favorites.json"))

        HomeViewModel(store: store).forgetPurgedMedia(images: images, sounds: sounds, favorites: favorites)

        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.appendingPathComponent("S1.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.appendingPathComponent("S2.m4a").path))
    }
}
