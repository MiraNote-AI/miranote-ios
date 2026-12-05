import XCTest
@testable import MiraNote

/// At launch the photos earlier chats sent go: every chat photo folder,
/// this app's own and UI tests' per-process ones, and nothing else in tmp
/// (#293).
@MainActor
final class ChatPhotosLeftBehindTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChatPhotosLeftBehindTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func put(_ file: String, in subfolder: String) throws {
        let directory = folder.appendingPathComponent(subfolder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: directory.appendingPathComponent(file))
    }

    private func exists(_ subfolder: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(subfolder).path)
    }

    func testEveryChatPhotoFolderGoesAndNothingElse() throws {
        try put("a.png", in: "ChatPhotos")
        try put("b.png", in: "ChatPhotos-uitest-4242")
        try put("c.png", in: "ChatPhotosOfMine")
        try put("d.png", in: "MiraNoteImages")

        MiraChatView.forgetPhotosLeftBehind(in: folder)

        XCTAssertFalse(exists("ChatPhotos"), "the app's chat photos")
        XCTAssertFalse(exists("ChatPhotos-uitest-4242"), "a UI test launch's")
        XCTAssertTrue(exists("ChatPhotosOfMine"), "not a chat photo folder")
        XCTAssertTrue(exists("MiraNoteImages"), "nothing else")
    }

    func testNothingToForgetIsFine() {
        MiraChatView.forgetPhotosLeftBehind(in: folder)
        MiraChatView.forgetPhotosLeftBehind(in: folder.appendingPathComponent("missing"))
        XCTAssertTrue(exists(""), "the folder itself stays")
    }
}
