import XCTest
@testable import MiraNoteKit

/// ios #340: text fits and one-tap layouts move other people's elements;
/// the merge counts those moves as ordinary changes (design.md 2.2). The
/// moves come from the real `TextFit` and `PageLayout` code. Then the
/// files a merged page names, for the caller to fetch.
final class SharedPageMergeEditsTests: SharedPageMergeCase {
    /// The page with Ann's words grown to 160 pt: the fit pushes the photo.
    private func grown(_ items: [CanvasItem]) -> [CanvasItem] {
        TextFit.apply(to: items) { $0.id == words.id ? 160 : nil }
    }

    /// The page laid out by a one-tap template, on a 360 pt page.
    private func laidOut(_ items: [CanvasItem]) -> [CanvasItem] {
        PageLayout.apply(.cover, to: items, pageWidth: 360, textHeight: { _, _ in 60 }, photoAspect: { _ in 1.25 })
    }

    private func framed(_ item: CanvasItem) -> CanvasItem {
        var framed = item
        if case .image(var ref) = item.content {
            ref.frameName = "polaroid"
            framed.content = .image(ref)
        }
        return framed
    }

    // MARK: Text fits

    func testMyTextFitPushBeatsTheirEditOfThePushedPhotoAsTheLaterSave() throws {
        let fitted = grown([words, photo])
        let pushed = try XCTUnwrap(fitted.first { $0.id == photo.id })
        XCTAssertEqual(pushed.position.y, photo.position.y + 100, accuracy: 0.5, "the fit pushed the photo")

        let result = merge(mine: page(fitted), theirs: page([words, framed(photo)]))

        XCTAssertEqual(item(result, photo.id), pushed, "both changed the photo: mine, the later save")
        XCTAssertEqual(item(result, words.id), fitted.first { $0.id == words.id })
        XCTAssertEqual(result.changedOnBoth, [photo.id])
        XCTAssertEqual(author(result, photo.id), sam, "a push does not make the photo mine")
    }

    /// The other way round mine's photo still wins, so Ann's grown words
    /// can run under it until the page is fitted again.
    func testTheirTextFitPushLosesThePhotoToMyEditOfIt() {
        let fitted = grown([words, photo])

        let result = merge(mine: page([words, framed(photo)]), theirs: page(fitted))

        XCTAssertEqual(item(result, photo.id), framed(photo))
        XCTAssertEqual(item(result, words.id), fitted.first { $0.id == words.id }, "Ann's fit of her words stays")
    }

    func testTheirTextFitPushComesThroughBesideMyNewSticker() {
        let fitted = grown([words, photo])
        let sticker = text("sticker", down: 40, layer: 3)

        let result = merge(mine: page([words, photo, sticker]), theirs: page(fitted))

        XCTAssertEqual(item(result, words.id), fitted.first { $0.id == words.id })
        XCTAssertEqual(item(result, photo.id), fitted.first { $0.id == photo.id })
        XCTAssertEqual(item(result, sticker.id), sticker)
        XCTAssertEqual(Set(result.fromTheirs), [words.id, photo.id])
    }

    // MARK: One-tap layouts

    func testMyLayoutKeepsTheirNewPhotoWhereTheyPutIt() throws {
        let laid = laidOut([words, photo])
        XCTAssertFalse(PageLayout.sameArrangement(laid, [words, photo]), "the layout moved the page")
        let added = CanvasItem(content: .image(ImageRef(displayName: "q", fileName: "\(UUID().uuidString).jpg")),
                               position: CGPoint(x: 100, y: 700), size: CGSize(width: 120, height: 120), zIndex: 4)

        let result = merge(mine: page(laid), theirs: page([words, photo, added], newBy: ann))

        for element in laid { XCTAssertEqual(item(result, element.id), element, "mine's layout") }
        XCTAssertEqual(item(result, added.id), added, "Ann's photo, not laid out: mine never saw it")
        XCTAssertEqual(author(result, added.id), ann)
        XCTAssertEqual(result.fromTheirs, [added.id])
    }

    func testTheirLayoutComesThroughBesideMyNewSticker() {
        let laid = laidOut([words, photo])
        let sticker = text("sticker", down: 40, layer: 9)

        let result = merge(mine: page([words, photo, sticker], newBy: me), theirs: page(laid))

        for element in laid { XCTAssertEqual(item(result, element.id), element, "Ann's layout") }
        XCTAssertEqual(item(result, sticker.id), sticker)
        XCTAssertEqual(author(result, sticker.id), me)
    }

    // MARK: Files

    func testTheMergeNamesTheFilesItsPageUsesAndTheOnesMineLacks() throws {
        let annsPhoto = CanvasItem(content: .image(ImageRef(displayName: "a", fileName: "A.jpg")),
                                   position: CGPoint(x: 100, y: 600), zIndex: 2)
        let mySticker = CanvasItem(content: .sticker(GeneratedSticker(prompt: "tram", symbolName: "tram",
                                                                      fileName: "S.png")),
                                   position: CGPoint(x: 100, y: 800), zIndex: 3)
        let photoFile = try XCTUnwrap(photo.fileName)

        let result = merge(mine: page([words, photo, mySticker], newBy: me),
                           theirs: page([words, photo, annsPhoto], newBy: ann) { $0.backgroundFileName = "B.jpg" })

        XCTAssertEqual(Set(result.fileNames), [photoFile, "A.jpg", "S.png", "B.jpg"])
        XCTAssertEqual(Set(result.newFileNames), ["A.jpg", "B.jpg"], "the files to fetch before a snapshot")
    }
}

private extension CanvasItem {
    var fileName: String? {
        if case .image(let ref) = content { return ref.fileName }
        return nil
    }
}
