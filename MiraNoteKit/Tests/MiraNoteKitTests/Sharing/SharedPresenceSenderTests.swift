import XCTest
@testable import MiraNoteKit

/// ios #340 (IOS-6) part 2: what the editor will use to say the writer is
/// editing (design.md 2.3): `editing: true` at once and every 20 s,
/// `false` on stop; best effort, never through the outbox.
final class SharedPresenceSenderTests: SharedPresenceCase {
    private func presenceCalls() -> Int { api.calls.filter { $0 == "PUT presence" }.count }

    func testTrueAtOnceThenEvery20SecondsAndFalseOnStop() async {
        api.now = { [unowned self] in clock }
        let sleeps = Sleeps()
        let engine = engine(sleep: { seconds in try await sleeps.sleep(seconds) })
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        let sender = engine.presenceSender()

        sender.start(page: sintra, in: lisbon)
        await waitFor { presenceCalls() == 1 && sleeps.waiting.count == 1 }
        XCTAssertEqual(api.serverEditors(of: sintra, in: lisbon), [me], "true at once")
        XCTAssertEqual(sleeps.asked, [20])

        clock.addTimeInterval(20)
        sleeps.wakeAll()
        await waitFor { presenceCalls() == 2 && sleeps.waiting.count == 1 }
        XCTAssertEqual(sleeps.asked, [20, 20])
        clock.addTimeInterval(30)
        XCTAssertEqual(api.serverEditors(of: sintra, in: lisbon), [me], "renewed at 20 s: held to 65 s")

        sender.start(page: sintra, in: lisbon)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(presenceCalls(), 2, "the same page goes on as it is")

        sender.stop()
        XCTAssertNil(sender.page)
        sleeps.wakeAll()
        await waitFor { presenceCalls() == 3 }
        XCTAssertEqual(api.serverEditors(of: sintra, in: lisbon), [], "false on stop")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(sleeps.waiting.count, 0, "no beat after stop")
        XCTAssertEqual(presenceCalls(), 3)
    }

    func testAFailureIsLetGoAndNothingGoesThroughTheOutbox() async {
        let sleeps = Sleeps()
        let engine = engine(sleep: { seconds in try await sleeps.sleep(seconds) })
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        let calls = api.calls.count
        let sender = engine.presenceSender()

        api.failures["PUT presence"] = [.network(.offline)]
        sender.start(page: sintra, in: lisbon)
        await waitFor { presenceCalls() == 1 && sleeps.waiting.count == 1 }
        XCTAssertEqual(api.serverEditors(of: sintra, in: lisbon), [], "the first beat failed, quietly")
        sleeps.wakeAll()
        await waitFor { presenceCalls() == 2 && sleeps.waiting.count == 1 }
        XCTAssertEqual(api.serverEditors(of: sintra, in: lisbon), [me], "the next beat went")

        api.failures["PUT presence"] = [.unavailable(status: 503)]
        sender.stop()
        sleeps.wakeAll()
        await waitFor { presenceCalls() == 3 }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(engine.library.outbox.isEmpty, "never queued, not even a failed false")
        XCTAssertEqual(Array(api.calls.dropFirst(calls)), Array(repeating: "PUT presence", count: 3),
                       "no other call")
    }

    func testStartingAnotherPageStopsTheFirst() async {
        let sleeps = Sleeps()
        let engine = engine(sleep: { seconds in try await sleeps.sleep(seconds) })
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        let belem = together("Belem", in: lisbon)
        let sender = engine.presenceSender()

        sender.start(page: sintra, in: lisbon)
        await waitFor { api.serverEditors(of: sintra, in: lisbon) == [me] }
        sender.start(page: belem, in: lisbon)
        sleeps.wakeAll()
        await waitFor {
            api.serverEditors(of: sintra, in: lisbon).isEmpty && api.serverEditors(of: belem, in: lisbon) == [me]
        }
        XCTAssertEqual(sender.page?.id, belem)
    }
}

/// ios #340 (IOS-6) part 2: a page made together that is open in the
/// reader is pulled every 10 s (design.md 1.6, step 5), by the loop that
/// pulls every 15 s for a collection on screen; never while the app is
/// not in front. Each is one sync with every cursor.
final class SharingReaderRefreshTests: SharedPresenceCase {
    func testAPageMadeTogetherInTheReaderIsPulledEvery10Seconds() async {
        let sleeps = Sleeps()
        let engine = engine(sleep: { seconds in try await sleeps.sleep(seconds) })
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        let pasteis = own("Pasteis", by: sam, in: lisbon)
        await engine.pull(.refresh)

        engine.watch(lisbon)
        await waitFor { sleeps.asked == [15] }
        engine.read(sintra, in: lisbon)
        await waitFor { sleeps.asked == [15, 10] }
        let before = syncs()
        sleeps.wakeAll()
        await waitFor { syncs() == before + 1 && sleeps.waiting.count == 1 }
        XCTAssertEqual(sleeps.asked, [15, 10, 10], "one loop, at 10 s")
        XCTAssertEqual(api.lastCursors.keys.sorted { $0.uuidString < $1.uuidString }, [lisbon], "every cursor")

        engine.read(nil, in: lisbon)
        await waitFor { sleeps.asked.last == 15 }
        XCTAssertEqual(sleeps.asked.count, 4, "the reader closed: the collection's 15 s again")
        engine.read(pasteis, in: lisbon)
        await waitFor { sleeps.asked.count == 5 }
        XCTAssertEqual(sleeps.asked.last, 15, "an own page is not pulled for")

        engine.watch(nil)
        engine.read(nil, in: lisbon)
        let asked = sleeps.asked.count
        let pulls = syncs()
        sleeps.wakeAll()
        for _ in 0..<40 { await Task.yield() }
        XCTAssertEqual(sleeps.asked.count, asked, "nothing on screen: no loop")
        XCTAssertEqual(syncs(), pulls)
    }

    func testNothingIsPulledWhileTheAppIsNotInFront() async {
        let sleeps = Sleeps()
        let engine = engine(sleep: { seconds in try await sleeps.sleep(seconds) })
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        engine.read(sintra, in: lisbon)
        await waitFor { sleeps.asked == [10] }
        let before = syncs()

        engine.setInFront(false)
        sleeps.wakeAll()
        for _ in 0..<40 { await Task.yield() }
        XCTAssertEqual(syncs(), before, "in the background: no pull")
        XCTAssertEqual(sleeps.asked, [10])

        engine.setInFront(true)
        await waitFor { sleeps.asked == [10, 10] }
        sleeps.wakeAll()
        await waitFor { syncs() == before + 1 }
    }

    func testAPullWhileReadingBringsTheNewVersionAndOpeningFetchesItsFiles() async {
        let engine = engine()
        let (lisbon, sintra) = await lisbonWithSintra(engine)
        await engine.open(sintra, in: lisbon)
        let photo = UUID()
        api.serverStore(asset: photo, data: Data("sun".utf8))
        var memory = Memory(title: "Sintra")
        memory.items = [CanvasItem(content: .image(ImageRef(displayName: "p", fileName: "\(photo.uuidString).jpg")),
                                   position: .zero)]
        api.serverSave(page: SharedPageChange(id: sintra, seq: 0, mode: .together, authorID: ann, version: 2,
                                              doc: SharedPageDoc(memory: memory)), in: lisbon)
        api.serverSetEditing(sam, page: sintra, in: lisbon)
        let calls = api.calls.count

        await engine.pull(.pageOnScreen)
        XCTAssertEqual(Array(api.calls.dropFirst(calls)), ["POST sync"], "one sync, no page route")
        let page = engine.library.collection(lisbon)?.pages.first { $0.id == sintra }
        XCTAssertEqual(page?.version, 2, "updated in place")
        XCTAssertEqual(engine.editors(of: sintra, in: lisbon), [sam], "and who is adding, from the same answer")
        XCTAssertFalse(engine.store.hasMedia("\(photo.uuidString).jpg"), "metered: the reader asks for it")

        await engine.open(sintra, in: lisbon)
        XCTAssertTrue(engine.store.hasMedia("\(photo.uuidString).jpg"))
        XCTAssertEqual(engine.library.collection(lisbon)?.pages.first { $0.id == sintra }?.lastSeenVersion, 2,
                       "seen as it shows")
    }
}
