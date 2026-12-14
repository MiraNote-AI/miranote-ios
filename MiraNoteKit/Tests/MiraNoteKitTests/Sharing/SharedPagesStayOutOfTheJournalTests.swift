import XCTest
@testable import MiraNoteKit

/// ios #319, Q12 and design.md 10.1: the star jar, library search and so
/// Mira's library Q&A (its `ChatNote`s come from `LibrarySearch`) read
/// the journal only. A shared page on this phone never reaches them.
final class SharedPagesStayOutOfTheJournalTests: SharingSyncCase {
    func testASharedPageIsNoStarAndNoSearchHit() async throws {
        let engine = engine()
        let collection = await joined(engine, pages: ["Tram 28 in Lisbon"])
        XCTAssertEqual(engine.library.collection(collection)?.pages.count, 1, "the shared page is on this phone")

        let journalPage = Memory(title: "Tram 28 at home", createdAt: clock, hasBeenSaved: true)
        let home = HomeViewModel(store: InMemoryCollectionStore(
            collections: [MemoryCollection(title: "Daily Log", memories: [journalPage])]))

        let hits = LibrarySearch.find("Tram 28", in: home.library)
        XCTAssertEqual(hits.map(\.memory.id), [journalPage.id], "Mira's library Q&A sees the journal page only")

        let always = DateInterval(start: .distantPast, end: .distantFuture)
        XCTAssertEqual(StarJar.stars(in: home.library, during: always).map(\.id), [journalPage.id],
                       "the jar holds the journal's stars only")
        XCTAssertFalse(home.collections.contains { $0.id == collection }, "the journal holds no shared collection")
    }
}
