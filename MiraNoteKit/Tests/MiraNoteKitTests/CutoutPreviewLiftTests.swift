import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MiraNoteKit

/// #314 follow-up: the Cutout preview is lifted from a copy of at most
/// 768 px and kept as a thumbnail of at most 192 px, whatever the photo's
/// size; a small photo is never enlarged.
final class CutoutPreviewLiftTests: XCTestCase {
    /// Lifts a disc out of whatever it is given, at the size it was given,
    /// recording that size.
    private final class DiscMatte: ForegroundMatte, @unchecked Sendable {
        var seen: [CGSize] = []
        var subject = true

        func removeBackground(_ image: Data) throws -> Data {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(image as CFData, nil))
            let input = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            seen.append(CGSize(width: input.width, height: input.height))
            guard subject else { throw ForegroundMatteError.noSubject }
            return try CutoutPreviewLiftTests.png(width: input.width, height: input.height, disc: true, clear: true)
        }
    }

    static func png(width: Int, height: Int, disc: Bool, clear: Bool = false) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if !clear {
            context.setFillColor(red: 0.6, green: 0.2, blue: 0.2, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        if disc {
            context.setFillColor(red: 0.9, green: 0.8, blue: 0.7, alpha: 1)
            let side = Double(min(width, height)) * 0.5
            context.fillEllipse(in: CGRect(x: (Double(width) - side) / 2, y: (Double(height) - side) / 2,
                                           width: side, height: side))
        }
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(CutoutPreviewLift.png(image))
    }

    private func longest(_ size: CGSize?) -> CGFloat { max(size?.width ?? 0, size?.height ?? 0) }

    func testAStoredPhotoIsLiftedAt768AndKeptAt192() throws {
        let matte = DiscMatte()
        let photo = try Self.png(width: 1080, height: 1440, disc: true)

        let preview = try XCTUnwrap(try CutoutPreviewLift.thumbnail(of: photo, with: matte))

        XCTAssertEqual(longest(matte.seen.first), 768, "the matte saw the 768 px copy")
        XCTAssertEqual(matte.seen.first?.width, 576, "aspect kept")
        XCTAssertLessThanOrEqual(max(preview.width, preview.height), 192, "the kept preview is a thumbnail")
        XCTAssertGreaterThan(min(preview.width, preview.height), 0)
        // Cropped to the subject first: the disc (half the short side) fills it.
        XCTAssertEqual(Double(preview.width), Double(preview.height), accuracy: 1, "the disc, not the whole frame")
    }

    func testASmallPhotoIsNeverEnlarged() throws {
        let matte = DiscMatte()
        let photo = try Self.png(width: 120, height: 80, disc: true)
        let preview = try XCTUnwrap(try CutoutPreviewLift.thumbnail(of: photo, with: matte))
        XCTAssertEqual(matte.seen.first, CGSize(width: 120, height: 80))
        XCTAssertLessThanOrEqual(max(preview.width, preview.height), 120)
    }

    func testNoSubjectIsThrownAndNoImageIsNil() throws {
        let matte = DiscMatte()
        matte.subject = false
        XCTAssertThrowsError(try CutoutPreviewLift.thumbnail(of: try Self.png(width: 900, height: 900, disc: false),
                                                             with: matte)) { error in
            XCTAssertEqual(error as? ForegroundMatteError, .noSubject)
        }
        XCTAssertNil(try CutoutPreviewLift.thumbnail(of: Data("not an image".utf8), with: DiscMatte()))
    }
}
