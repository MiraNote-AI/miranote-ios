import XCTest
@testable import MiraNoteKit

/// ios #316 part 1: `Documents/Shared/shared.json` and `media/`, apart from
/// the journal.
@MainActor
final class SharedStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var sharedFolder: URL { root.appendingPathComponent("Shared", isDirectory: true) }

    static func sampleLibrary() -> SharedLibrary {
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let image = CanvasItem(content: .image(ImageRef(displayName: "Tram", fileName: "A7D2.jpg")),
                               position: CGPoint(x: 120, y: 340), size: CGSize(width: 170, height: 220))
        let memory = Memory(title: "Tram 28", createdAt: created, items: [image])
        let page = SharedPage(id: UUID(), author: "user-1", version: 3,
                              doc: SharedPageDoc(memory: memory, authors: [image.id.uuidString: "user-1"]),
                              status: .failed(reason: "too_large"), lastSeenVersion: 2, snapshotAssetID: UUID())
        let collection = SharedCollection(id: UUID(), title: "Lisbon, May", ownerID: "user-1", role: .owner,
                                          members: [SharedMember(userID: "user-1", displayName: "Ann", role: .owner)],
                                          cursor: 41, pages: [page])
        let upload = SharedAssetUpload(assetID: UUID(), pageID: page.id, kind: .photo,
                                       contentType: "image/jpeg", fileName: "A7D2.jpg")
        return SharedLibrary(
            accountID: "user-1", collections: [collection],
            outbox: [OutboxOperation(collectionID: collection.id, kind: .uploadAsset(upload)),
                     OutboxOperation(collectionID: collection.id, kind: .putPage(pageID: page.id), attempts: 2,
                                     notBefore: created, failure: SharingFailure(status: 413, reason: "too_large"))],
            origins: [UUID().uuidString: [SharedOrigin(collectionID: collection.id, pageID: page.id,
                                                       copiedSavedAt: created)]],
            removals: [SharedRemoval(collectionID: UUID(), title: "Gone", why: .deleted)]
        )
    }

    func testLibraryRoundTripsThroughSharedJSON() {
        let store = SharedStore(directory: sharedFolder)
        XCTAssertEqual(store.load(), SharedLibrary(), "no file yet: an empty library")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path), "loading writes nothing")

        let library = Self.sampleLibrary()
        store.save(library)

        XCTAssertEqual(store.fileURL.path, sharedFolder.appendingPathComponent("shared.json").path)
        XCTAssertEqual(SharedStore(directory: sharedFolder).load(), library)
    }

    func testUnreadableFileIsKeptAsideNotOverwritten() throws {
        let store = SharedStore(directory: sharedFolder)
        try FileManager.default.createDirectory(at: sharedFolder, withIntermediateDirectories: true)
        let original = Data(#"{"collections": "a later build"}"#.utf8)
        try original.write(to: store.fileURL)

        XCTAssertEqual(store.load(), SharedLibrary())
        store.save(Self.sampleLibrary())

        let aside = try FileManager.default.contentsOfDirectory(atPath: sharedFolder.path)
            .filter { $0.hasPrefix("shared.unreadable-") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: sharedFolder.appendingPathComponent(try XCTUnwrap(aside.first))), original)
    }

    func testMediaFolderIsExcludedFromBackupAndTheLibraryIsNot() throws {
        let store = SharedStore(directory: sharedFolder)
        store.save(SharedLibrary(accountID: "user-1"))
        try store.saveMedia(Data([1, 2, 3]), fileName: "B1.jpg")

        XCTAssertTrue(store.hasMedia("B1.jpg"))
        XCTAssertEqual(store.mediaURL("B1.jpg").deletingLastPathComponent().path,
                       sharedFolder.appendingPathComponent("media").path)
        let media = try store.mediaDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(media.isExcludedFromBackup, true)
        let file = try store.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(file.isExcludedFromBackup, false, "shared.json keeps the outbox: backed up")
    }

    func testWipeRemovesTheSharedFolderOnly() throws {
        let journal = root.appendingPathComponent("collections.json")
        try Data("journal".utf8).write(to: journal)
        let store = SharedStore(directory: sharedFolder)
        store.save(Self.sampleLibrary())
        try store.saveMedia(Data([1]), fileName: "B1.jpg")

        store.wipe()

        XCTAssertFalse(FileManager.default.fileExists(atPath: sharedFolder.path))
        XCTAssertEqual(store.load(), SharedLibrary())
        XCTAssertEqual(try Data(contentsOf: journal), Data("journal".utf8), "the journal is untouched")

        let documents = SharedStore(directory: root)
        documents.wipe()
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path), "only a folder named Shared is wiped")
    }

    func testDefaultLocationIsDocumentsShared() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        XCTAssertEqual(SharedStore.defaultDirectory.path, documents.appendingPathComponent("Shared").path)
        XCTAssertEqual(SharedStore.defaultMediaDirectory.path, documents.appendingPathComponent("Shared/media").path)
    }
}
