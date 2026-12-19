import XCTest
@testable import MiraNoteKit

/// ios #340: `SharedPagePlacement.separate`, the pure step after the merge,
/// for each kind, and what never moves.
final class SharedPagePlacementTests: XCTestCase {
    let me = "00000000-0000-4000-8000-000000000001"
    let sam = "00000000-0000-4000-8000-0000000000b2"

    func text(_ words: String, at center: CGPoint, height: CGFloat = 50) -> CanvasItem {
        CanvasItem(content: .text(TextBlock(text: words)), position: center, size: CGSize(width: 260, height: height))
    }

    func doc(_ items: [CanvasItem]) -> SharedPageDoc {
        SharedPageDoc(memory: Memory(title: "Sintra", items: items))
    }

    func frame(_ item: CanvasItem) -> CGRect {
        CGRect(x: item.position.x - item.size.width / 2, y: item.position.y - item.size.height / 2,
               width: item.size.width, height: item.size.height)
    }

    func overlaps(_ lhs: CanvasItem, _ rhs: CanvasItem) -> Bool {
        let shared = frame(lhs).intersection(frame(rhs))
        return !shared.isNull && shared.width > 0 && shared.height > 0
    }

    /// base, mine = base + `mine`, theirs = base + `theirs`, merged = all.
    func separate(base: [CanvasItem], mine: [CanvasItem], theirs: [CanvasItem]) -> SharedPagePlacement.Result {
        SharedPagePlacement.separate(doc(base + theirs + mine), base: doc(base), mine: doc(base + mine),
                                     theirs: doc(base + theirs))
    }

    func testTwoTextsOnTheSameSpotMoveMineBelowWhatIsThere() {
        let fog = text("Sintra in the fog", at: CGPoint(x: 180, y: 85))
        let theirs = text("The sun came out", at: CGPoint(x: 180, y: 245))
        let mine = text("Tiles everywhere", at: CGPoint(x: 180, y: 245))
        let result = separate(base: [fog], mine: [mine], theirs: [theirs])
        XCTAssertEqual(result.moved, [mine.id])
        let items = result.doc.memory.items
        XCTAssertEqual(items.first { $0.id == theirs.id }?.position, theirs.position)
        XCTAssertEqual(items.first { $0.id == fog.id }?.position, fog.position)
        XCTAssertEqual(items.first { $0.id == mine.id }?.position,
                       ElementSpot.text(size: mine.size, below: 270), "the editor's Text rule")
    }

    func testAStickerOnTheSameSpotTakesTheNearestFreeSpot() {
        let side = StickerSpot.side
        let theirs = CanvasItem(content: .sticker(GeneratedSticker(prompt: "sun", symbolName: "sun.max",
                                                                   fileName: "a.png")),
                                position: CGPoint(x: 180, y: 300), size: CGSize(width: side, height: side))
        let tram = GeneratedSticker(prompt: "tram", symbolName: "tram", fileName: "b.png")
        let mine = CanvasItem(content: .sticker(tram), position: CGPoint(x: 180, y: 300),
                              size: CGSize(width: side, height: side))
        let result = separate(base: [], mine: [mine], theirs: [theirs])
        let placed = result.doc.memory.items.first { $0.id == mine.id }!
        XCTAssertEqual(result.moved, [mine.id])
        XCTAssertFalse(overlaps(placed, theirs))
        XCTAssertLessThan(hypot(placed.position.x - 180, placed.position.y - 300), side * 1.5,
                          "the free spot nearest where it was, as the sticker panel's Add")
    }

    func testAVoiceClipOnTheSameSpotGoesBelowWhatIsThere() {
        let theirs = CanvasItem(content: .sound(SoundClip(duration: 3, fileName: "a.m4a")),
                                position: CGPoint(x: 209, y: 190), size: CGSize(width: 200, height: 44))
        let mine = CanvasItem(content: .sound(SoundClip(duration: 4, fileName: "b.m4a")),
                              position: CGPoint(x: 209, y: 190), size: CGSize(width: 200, height: 44))
        let result = separate(base: [], mine: [mine], theirs: [theirs])
        XCTAssertEqual(result.doc.memory.items.first { $0.id == mine.id }?.position,
                       ElementSpot.sound(below: 212), "the editor's Voice rule")
    }

    func testATallTextMovesFurtherDownUntilItClears() {
        let theirs = text("The sun came out", at: CGPoint(x: 180, y: 245))
        let mine = text(String(repeating: "Tiles everywhere. ", count: 20), at: CGPoint(x: 180, y: 245), height: 300)
        let result = separate(base: [], mine: [mine], theirs: [theirs])
        let placed = result.doc.memory.items.first { $0.id == mine.id }!
        XCTAssertFalse(overlaps(placed, theirs))
        XCTAssertGreaterThanOrEqual(frame(placed).minY, frame(theirs).maxY)
    }

    func testNothingMovesThatIsNotAnAdditionOverAnotherAddition() {
        let lost = text("We got lost twice", at: CGPoint(x: 180, y: 165))
        var movedByTheirs = lost
        movedByTheirs.position = CGPoint(x: 180, y: 400)
        let mine = text("Tiles everywhere", at: CGPoint(x: 180, y: 400))
        let base = [lost]
        let result = SharedPagePlacement.separate(doc([movedByTheirs, mine]), base: doc(base),
                                                  mine: doc([lost, mine]), theirs: doc([movedByTheirs]))
        XCTAssertEqual(result.moved, [], "an element both had, moved by theirs: not an addition")

        let both = text("Same id on both sides", at: CGPoint(x: 180, y: 400))
        let shared = separate(base: [], mine: [both], theirs: [both])
        XCTAssertEqual(shared.moved, [], "added on both sides under one id: the merge kept mine, nothing to move")

        let apart = separate(base: [], mine: [text("Mine", at: CGPoint(x: 180, y: 600))],
                             theirs: [text("Theirs", at: CGPoint(x: 180, y: 300))])
        XCTAssertEqual(apart.moved, [], "no overlap, nothing moves")
    }

    func testOnAFullPageTheTextGoesWhereTheEditorPutsIt() {
        let theirs = text("The sun came out", at: CGPoint(x: 180, y: 3990))
        let mine = text("Tiles everywhere", at: CGPoint(x: 180, y: 3990))
        let result = separate(base: [], mine: [mine], theirs: [theirs])
        XCTAssertEqual(result.doc.memory.items.first { $0.id == mine.id }?.position,
                       CGPoint(x: 180, y: ElementSpot.lowest),
                       "the page cannot grow further: at the editor's lowest spot, as a new block there would be")
    }

    func testTheEditorsRulesAreTheOnesItUsed() {
        XCTAssertEqual(ElementSpot.text(size: CGSize(width: 230, height: 40), below: 0), CGPoint(x: 180, y: 130),
                       "a near-empty page: top a third down the card")
        XCTAssertEqual(ElementSpot.text(size: CGSize(width: 230, height: 40), below: 300), CGPoint(x: 180, y: 370))
        XCTAssertEqual(ElementSpot.photo(size: CGSize(width: 170, height: 150), photosBefore: 0, below: 100),
                       CGPoint(x: 152, y: 235))
        XCTAssertEqual(ElementSpot.photo(size: CGSize(width: 170, height: 150), photosBefore: 2, below: 100).x, 208)
        XCTAssertEqual(ElementSpot.sound(below: 0), CGPoint(x: 209, y: 190))
        XCTAssertEqual(ElementSpot.sound(below: 300), CGPoint(x: 209, y: 360))
    }
}
