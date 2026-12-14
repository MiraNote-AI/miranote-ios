import XCTest
@testable import MiraNoteKit

/// ios #316 part 5: when the app pulls (design.md 5.1), and files lazily:
/// snapshots first, a page's files on open, the rest on Wi-Fi.
final class SharingPullTests: SharingSyncCase {
    // MARK: Triggers

    func testHomePullsAtMostEvery30Seconds() async {
        let engine = engine()
        _ = await joined(engine)
        await engine.pull(.home)
        XCTAssertEqual(syncs(), 1, "within 30 s of joining's pull")
        clock.addTimeInterval(31)
        await engine.pull(.home)
        XCTAssertEqual(syncs(), 2)
        clock.addTimeInterval(10)
        await engine.pull(.home)
        XCTAssertEqual(syncs(), 2)
        await engine.pull(.refresh)
        await engine.pull(.foreground)
        XCTAssertEqual(syncs(), 4, "only Home waits")
    }

    func testARateLimitedPullWaitsForRetryAfter() async {
        let engine = engine()
        _ = await joined(engine)
        api.failures["POST sync"] = [.rateLimited(retryAfter: 60)]
        await engine.pull(.refresh)
        clock.addTimeInterval(59)
        await engine.pull(.refresh)
        XCTAssertEqual(syncs(), 2)
        clock.addTimeInterval(2)
        await engine.pull(.refresh)
        XCTAssertEqual(syncs(), 3)
    }

    func testWatchingACollectionPullsEvery15Seconds() async throws {
        let sleeps = Sleeps()
        let engine = engine(sleep: { seconds in try await sleeps.sleep(seconds) })
        let collection = await joined(engine)
        engine.watch(collection)
        await eventually { sleeps.waiting.count == 1 }
        sleeps.wakeAll()
        await eventually { syncs() == 2 && sleeps.waiting.count == 1 }
        XCTAssertEqual(sleeps.asked, [15, 15])
        engine.watch(nil)
        sleeps.wakeAll()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(syncs(), 2, "stopped")
    }

    func testAWriteIsFollowedByAPull() async throws {
        let engine = engine(runsOnItsOwn: true, sleep: { _ in try await Task.sleep(nanoseconds: 60_000_000_000) })
        engine.createCollection(title: "Porto")
        await eventually { syncs() == 1 }
        XCTAssertEqual(api.calls, ["PUT collection", "POST sync"])
    }

    // MARK: Files

    func testSnapshotsFirstAPagesFilesWhenOpenedTheRestOnWiFi() async throws {
        let engine = engine()
        let collection = await joined(engine)
        let (snapshot, photo, otherPhoto) = (UUID(), UUID(), UUID())
        let page = annSaves("Tram", in: collection, photo: photo, snapshot: snapshot)
        annSaves("Belem", in: collection, photo: otherPhoto)
        await engine.pull(.refresh)

        XCTAssertTrue(engine.store.hasMedia("\(snapshot.uuidString).jpg"), "cards first")
        XCTAssertFalse(engine.store.hasMedia("\(photo.uuidString).jpg"), "not on a metered network")

        await engine.open(page, in: collection)
        XCTAssertEqual(try Data(contentsOf: engine.store.mediaURL("\(photo.uuidString).jpg")), Data("photo Tram".utf8))
        XCTAssertEqual(engine.library.collection(collection)?.pages.first { $0.id == page }?.lastSeenVersion, 1)
        XCTAssertFalse(engine.store.hasMedia("\(otherPhoto.uuidString).jpg"))

        unmetered = true
        await engine.pull(.refresh)
        XCTAssertTrue(engine.store.hasMedia("\(otherPhoto.uuidString).jpg"))
        let asked = api.calls.filter { $0 == "POST asset urls" }.count
        await engine.pull(.refresh)
        XCTAssertEqual(api.calls.filter { $0 == "POST asset urls" }.count, asked, "what is here is not asked again")
    }

    func testNotAMemberAnyMoreWhenAskingForFilesDropsTheCollection() async throws {
        let engine = engine()
        let collection = await joined(engine)
        let page = annSaves("Tram", in: collection, photo: UUID())
        await engine.pull(.refresh)
        api.failures["POST asset urls"] = [.refused(status: 403, reason: .notMember, detail: nil)]
        await engine.open(page, in: collection)
        XCTAssertNil(engine.library.collection(collection))
    }
}
