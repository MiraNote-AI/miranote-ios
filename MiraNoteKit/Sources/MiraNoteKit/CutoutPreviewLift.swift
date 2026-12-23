import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The photo editor's Cutout preview (#314), lifted small. The matte sees
/// a copy at most `liftSide` px on its longest side, and what comes back
/// is the subject cropped to its visible pixels and shrunk to at most
/// `thumbnailSide` px: a 64 pt tile at 3x. A photo is kept at up to
/// 1440 px; lifted at that size, each opened photo held a decoded
/// full-size cut-out (about 8 MB) for that tile, and Vision took longer.
public enum CutoutPreviewLift {
    public static let liftSide = 768
    public static let thumbnailSide = 192

    /// The preview of `photo`'s subject; nil when the bytes are no image.
    /// Throws what the matte throws (`ForegroundMatteError.noSubject` when
    /// there is nothing to lift).
    public static func thumbnail(of photo: Data, with matte: ForegroundMatte) throws -> CGImage? {
        guard let small = scaled(photo, toAtMost: liftSide).flatMap(png) else { return nil }
        let cut = StickerTrim.croppedToOpaqueBounds(try matte.removeBackground(small))
        return scaled(cut, toAtMost: thumbnailSide)
    }

    /// The image at most `side` px on its longest side, never enlarged,
    /// its orientation applied.
    static func scaled(_ data: Data, toAtMost side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(side, max(width, height))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
