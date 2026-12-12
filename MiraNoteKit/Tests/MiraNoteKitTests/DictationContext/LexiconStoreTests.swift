import XCTest
@testable import MiraNoteKit

final class LexiconStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("lexicon.json")
    }

    func testMergingAddsNewTermsAndBumpsExisting() {
        let entries = LexiconStore.merging(["MiraNote"], into: [], at: now)
        XCTAssertEqual(entries.map(\.text), ["MiraNote"])
        XCTAssertEqual(entries[0].count, 1)

        let bumped = LexiconStore.merging(["MiraNote"], into: entries, at: now)
        XCTAssertEqual(bumped[0].count, 2)
        XCTAssertEqual(bumped[0].lastSeen, now)
    }

    func testMergingIsCaseInsensitive() {
        let entries = LexiconStore.merging(["Trader Joe's"], into: [], at: now)
        let bumped = LexiconStore.merging(["TRADER JOE'S"], into: entries, at: now)
        XCTAssertEqual(bumped.count, 1)
        XCTAssertEqual(bumped[0].count, 2)
        XCTAssertEqual(bumped[0].text, "Trader Joe's", "keeps the first-seen casing")
    }

    func testFrequencyOutranksRecencyAlone() {
        // "frequent" seen 20 times a month ago vs. "fresh" seen once today:
        // frequency should still put "frequent" first.
        let monthAgo = now.addingTimeInterval(-30 * 24 * 3600)
        var entries = [LexiconEntry(text: "frequent", count: 20, lastSeen: monthAgo)]
        entries = LexiconStore.merging(["fresh"], into: entries, at: now)
        XCTAssertEqual(entries.map(\.text), ["frequent", "fresh"])
    }

    func testTopCapacityIsEnforced() {
        let many = (0..<(LexiconStore.capacity + 50)).map { "term\($0)" }
        let entries = LexiconStore.merging(many, into: [], at: now)
        XCTAssertEqual(entries.count, LexiconStore.capacity)
    }

    func testSaveThenLoadRoundTrips() throws {
        let store = LexiconStore(file: tempFile())
        let entries = [LexiconEntry(text: "MiraNote", count: 3, lastSeen: now)]
        try store.save(entries)
        XCTAssertEqual(store.load(), entries)
    }

    func testLoadOfMissingFileIsEmpty() {
        XCTAssertEqual(LexiconStore(file: tempFile()).load(), [])
    }

    func testLoadOfCorruptFileSetsItAsideAndReturnsEmpty() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        XCTAssertEqual(LexiconStore(file: file).load(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the bad file should be moved aside")
    }
}
