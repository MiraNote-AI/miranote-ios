import XCTest
@testable import MiraNoteKit

/// ios #340: two people adding to a page made together at once each get
/// the editor's next free spot on their own copy, often the same one. The
/// merged save moves the saver's addition to the editor's next free spot
/// on the merged page; theirs's never moves, and neither does anything the
/// base had. Through the engine's 409 loop, with the API the branch had
/// before the placement step, so these fail on it.
final class SharedTogetherPlacementTests: SharedTogetherCase {
    func frame(_ item: CanvasItem) -> CGRect {
        CGRect(x: item.position.x - item.size.width / 2, y: item.position.y - item.size.height / 2,
               width: item.size.width, height: item.size.height)
    }

    func overlap(_ lhs: CanvasItem, _ rhs: CanvasItem) -> Bool {
        let shared = frame(lhs).intersection(frame(rhs))
        return !shared.isNull && shared.width > 0 && shared.height > 0
    }

    func item(_ id: UUID, in doc: SharedPageDoc?) throws -> CanvasItem {
        try XCTUnwrap(doc?.memory.items.first { $0.id == id })
    }

    func testTwoLinesAddedAtOnceOnTheSameSpotNoLongerOverlap() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let mine = line("Tiles everywhere", top: 300)
        var sams: CanvasItem?
        try edit(engine, { $0.items.append(mine) }, beforeSave: { sams = try samAdds("The sun came out", top: 300) })

        await engine.drain()

        let server = try XCTUnwrap(api.serverPage(sintra, in: lisbon)?.doc)
        let theirs = try item(try XCTUnwrap(sams).id, in: server)
        let placed = try item(mine.id, in: server)
        XCTAssertEqual(theirs.position, CGPoint(x: 180, y: 300), "Sam's line never moves")
        XCTAssertFalse(overlap(placed, theirs), "\(frame(placed)) over \(frame(theirs))")
        XCTAssertEqual(placed.position, CGPoint(x: 180, y: 395),
                       "where Text puts a new block: centered, 70 below what is there (325)")
        XCTAssertEqual(placed.size, mine.size)
        XCTAssertEqual(server.authors[mine.id.uuidString], me, "still the saver's")
        XCTAssertEqual(server.authors[theirs.id.uuidString], sam)
        for other in server.memory.items where other.id != placed.id {
            XCTAssertFalse(overlap(placed, other), "clear of everything")
        }
        XCTAssertEqual(server.memory.body.components(separatedBy: "\n\n").last, "Tiles everywhere",
                       "the body follows the page's order after the move")
    }

    func testAPhotoBothAddedOnTheSameSpotMovesMineBelowWhatIsThere() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let file = try images.save(SharedImageFixtures.png(alpha: false), id: UUID())
        let mine = CanvasItem(content: .image(ImageRef(displayName: "tiles", fileName: file)),
                              position: CGPoint(x: 180, y: 400), size: CGSize(width: 260, height: 180))
        let sun = UUID()
        api.serverStore(asset: sun, data: SharedImageFixtures.png(alpha: false, red: 0.3))
        let theirs = CanvasItem(content: .image(ImageRef(displayName: "sun", fileName: "\(sun).png")),
                                position: CGPoint(x: 180, y: 400), size: CGSize(width: 260, height: 180))
        try edit(engine, { $0.items.append(mine) }, beforeSave: {
            try api.serverEdit(page: sintra, in: lisbon, by: sam) { $0.items.append(theirs) }
        })

        await engine.drain()

        let server = try XCTUnwrap(api.serverPage(sintra, in: lisbon)?.doc)
        let kept = try item(theirs.id, in: server)
        let placed = try item(mine.id, in: server)
        XCTAssertEqual(kept.position, theirs.position, "Sam's photo never moves")
        XCTAssertFalse(overlap(placed, kept))
        XCTAssertEqual(placed.position, CGPoint(x: 180, y: 640),
                       "where Image puts a new photo: 60 below what is there (490), the second photo centered")
        XCTAssertEqual(server.authors[mine.id.uuidString], me)
        XCTAssertFalse(drawn.isEmpty, "the merged page is drawn with the photo where it went")
    }

    func testOnlyTwoAdditionsAreSeparatedNotAnAdditionOverWhatBaseHad() async throws {
        let engine = engine()
        await lisbonWithSintra(engine)
        let mine = line("Tiles everywhere", top: 140)
        try edit(engine, { $0.items.append(mine) }, beforeSave: { try samAdds("The sun came out", top: 500) })

        await engine.drain()

        let server = try XCTUnwrap(api.serverPage(sintra, in: lisbon)?.doc)
        XCTAssertEqual(try item(mine.id, in: server).position, mine.position,
                       "over \"We got lost twice\", which both had: left where the writer put it")
        XCTAssertEqual(server.memory.items.count, 4)
    }
}
