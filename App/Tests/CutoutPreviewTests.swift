import MiraNoteKit
import XCTest
@testable import MiraNote

/// #314: the photo editor lifts the subject on this phone as it opens, for
/// the Cutout step to preview. The preview never calls the studio (so no
/// server, no consent, no AI quota), changes nothing on the page and saves
/// nothing; without a matte or a subject there is none.
@MainActor
final class CutoutPreviewTests: XCTestCase {
    /// A matte that lifts every photo into the same PNG, or finds no
    /// subject, counting its calls.
    private struct CountingMatte: ForegroundMatte {
        final class Counter: @unchecked Sendable { var calls = 0 }
        var subject = true
        let counter = Counter()

        func removeBackground(_ image: Data) throws -> Data {
            counter.calls += 1
            guard subject else { throw ForegroundMatteError.noSubject }
            return MockImageStudioService.tinyPNG
        }
    }

    /// The mock studio, failing the test if anything is cut out with it.
    private struct NoCutoutStudio: ImageStudioService {
        let base = MockImageStudioService()
        func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data] {
            try await base.generate(kind: kind, prompt: prompt)
        }
        func cutout(image: Data, target: String?) async throws -> Data {
            XCTFail("the preview must not go through the studio")
            return try await base.cutout(image: image, target: target)
        }
        func stylize(image: Data, instruction: String) async throws -> Data {
            try await base.stylize(image: image, instruction: instruction)
        }
        func outline(image: Data) async throws -> Data { try await base.outline(image: image) }
        func describe(image: Data) async throws -> String { try await base.describe(image: image) }
    }

    private func makePhoto() throws -> (CanvasViewModel, CanvasItem.ID) {
        let fileName = try ImageFileStore().save(MockImageStudioService.tinyPNG, id: UUID())
        let editor = CanvasViewModel(memory: Memory())
        let id = try XCTUnwrap(editor.addImages([ImageRef(displayName: "photo", fileName: fileName)],
                                                around: CGPoint(x: 180, y: 200)).first)
        return (editor, id)
    }

    private func fileName(_ editor: CanvasViewModel, _ id: CanvasItem.ID) -> String? {
        guard case .image(let ref) = editor.item(id)?.content else { return nil }
        return ref.fileName
    }

    private func controller(_ editor: CanvasViewModel, _ id: CanvasItem.ID,
                            matte: ForegroundMatte?) -> PhotoEditController {
        PhotoEditController(itemID: id, editor: editor, studio: NoCutoutStudio(),
                            previewMatte: matte, onEdited: {}, onClose: {})
    }

    func testThePreviewIsLiftedOnThisPhoneAndChangesNothing() async throws {
        let (editor, id) = try makePhoto()
        let file = fileName(editor, id)
        let changes = editor.changeCount
        let depth = editor.undoDepth
        let matte = CountingMatte()
        let photoEdit = controller(editor, id, matte: matte)

        await photoEdit.liftCutoutPreview()

        XCTAssertNotNil(photoEdit.cutoutPreview, "the subject is there to preview")
        XCTAssertEqual(matte.counter.calls, 1)
        XCTAssertEqual(editor.changeCount, changes, "the preview changes nothing on the page")
        XCTAssertEqual(editor.undoDepth, depth, "and records no step")
        XCTAssertNotNil(file)
        XCTAssertEqual(fileName(editor, id), file, "still the photo, with its own pixels")
        XCTAssertFalse(photoEdit.working, "nothing runs in the editor's name")

        await photoEdit.liftCutoutPreview()
        XCTAssertEqual(matte.counter.calls, 1, "the same pixels are lifted once")
    }

    func testNoSubjectIsNoPreview() async throws {
        let (editor, id) = try makePhoto()
        let photoEdit = controller(editor, id, matte: CountingMatte(subject: false))
        await photoEdit.liftCutoutPreview()
        XCTAssertNil(photoEdit.cutoutPreview, "the step stays as it was")
        XCTAssertNil(photoEdit.notice, "and says nothing about it")
    }

    func testWithoutAnOnDeviceMatteThereIsNoPreview() async throws {
        let (editor, id) = try makePhoto()
        let photoEdit = controller(editor, id, matte: nil)
        await photoEdit.liftCutoutPreview()
        XCTAssertNil(photoEdit.cutoutPreview)
    }

    /// New pixels (an AI edit, Outline) are a new subject to lift; the
    /// old preview goes at once.
    func testNewPixelsAreLiftedAgain() async throws {
        let (editor, id) = try makePhoto()
        let matte = CountingMatte()
        let photoEdit = controller(editor, id, matte: matte)
        await photoEdit.liftCutoutPreview()
        XCTAssertNotNil(photoEdit.cutoutPreview)

        let edited = try ImageFileStore().save(MockImageStudioService.tinyPNG, id: UUID())
        editor.replaceImageFile(itemID: id, fileName: edited)
        await photoEdit.liftCutoutPreview()
        XCTAssertEqual(matte.counter.calls, 2, "the edited photo was lifted too")
        XCTAssertNotNil(photoEdit.cutoutPreview)
    }

    /// The preview kept for the 64 pt tile is at most 192 px, however big
    /// the photo and the matte's cut-out (follow-up 1: it held a decoded
    /// full-size cut-out per opened photo).
    func testTheKeptPreviewIsAtMost192Pixels() async throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let side = CGSize(width: 1080, height: 1440)
        let photo = UIGraphicsImageRenderer(size: side, format: format).pngData { context in
            UIColor.brown.setFill()
            context.fill(CGRect(origin: .zero, size: side))
        }
        let fileName = try ImageFileStore().save(photo, id: UUID())
        let editor = CanvasViewModel(memory: Memory())
        let id = try XCTUnwrap(editor.addImages([ImageRef(displayName: "big", fileName: fileName)],
                                                around: CGPoint(x: 180, y: 200)).first)
        let photoEdit = controller(editor, id, matte: BigLiftMatte())

        await photoEdit.liftCutoutPreview()

        let kept = try XCTUnwrap(photoEdit.cutoutPreview?.cgImage)
        XCTAssertLessThanOrEqual(max(kept.width, kept.height), 192, "a thumbnail, not the full cut-out")
        XCTAssertGreaterThan(min(kept.width, kept.height), 100, "still sharp enough for the tile")
    }

    /// Lifts a big disc out of anything: the subject of a 1440 px photo.
    private struct BigLiftMatte: ForegroundMatte {
        func removeBackground(_ image: Data) throws -> Data {
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: 1440, height: 1440), format: format).pngData { context in
                UIColor.white.setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 120, y: 120, width: 1200, height: 1200))
            }
        }
    }

    /// The UI tests' stand-in (`-CUTOUT_PREVIEW stub`) finds no subject in
    /// a flat photo, as Vision finds none on a flat backdrop, and lifts a
    /// photo with something in its middle.
    func testTheUITestStandInLiftsOnlyAPhotoWithASubject() throws {
        let stub = UITestPreviewMatte()
        XCTAssertThrowsError(try stub.removeBackground(MockImageStudioService.tinyPNG)) { error in
            XCTAssertEqual(error as? ForegroundMatteError, .noSubject)
        }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let disc = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120), format: format).pngData { context in
            UIColor.brown.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 36, y: 36, width: 48, height: 48))
        }
        let lifted = try stub.removeBackground(disc)
        let image = try XCTUnwrap(UIImage(data: lifted))
        XCTAssertEqual(image.size, CGSize(width: 120, height: 120))
    }
}
