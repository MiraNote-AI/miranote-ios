import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What leaves the phone carries no hidden data (design.md 10.1): every
/// image a shared page names is drawn again from its pixels and written
/// with no metadata at all, so no GPS, EXIF, TIFF, IPTC or XMP block can
/// survive, whatever the journal's file held. Photos are already
/// re-encoded on import (`PhotoTreatments`); this does not rely on it.
public enum SharedImageCleaning {
    public struct Clean: Equatable, Sendable {
        public var data: Data
        /// "jpg" or "png".
        public var fileExtension: String
        /// "image/jpeg" or "image/png", as the server takes them (api #175).
        public var contentType: String
    }

    /// The image again, as PNG when it has transparency (a sticker's
    /// cut-out), else as JPEG; `jpegOnly` (snapshots) always JPEG. The
    /// orientation tag is applied to the pixels, so none is needed. Nil
    /// when the bytes are not an image.
    public static func clean(_ data: Data, jpegOnly: Bool = false) -> Clean? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height, 1),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let png = !jpegOnly && hasAlpha(image)
        let type = png ? UTType.png : UTType.jpeg
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        else { return nil }
        // Only how to encode: no property that would write a metadata block.
        let encoding: [CFString: Any] = png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(destination, image, encoding as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        // ImageIO still writes a small Exif block (and, in a JPEG, a
        // Photoshop one) of its own: those go too.
        guard let bare = png ? withoutMetadataChunks(output as Data) : withoutMetadataSegments(output as Data)
        else { return nil }
        return Clean(data: bare, fileExtension: png ? "png" : "jpg", contentType: png ? "image/png" : "image/jpeg")
    }

    /// JPEG segments that describe pixels: JFIF (APP0), the color profile
    /// (APP2) and Adobe's color transform (APP14). Every other APPn (Exif
    /// and XMP are APP1, IPTC is in APP13) and comments go.
    static let keptJPEGSegments: Set<UInt8> = [0xE0, 0xE2, 0xEE]

    /// PNG chunks that describe pixels; text (`tEXt`, `zTXt`, `iTXt`, which
    /// holds XMP), `eXIf`, `tIME` and anything else go.
    static let keptPNGChunks: Set<String> = [
        "IHDR", "PLTE", "IDAT", "IEND", "tRNS", "cHRM", "gAMA", "iCCP", "sBIT", "sRGB", "bKGD", "pHYs", "cICP"
    ]

    /// The JPEG with only `keptJPEGSegments` before its image data; nil
    /// when the bytes are not a JPEG this can read.
    static func withoutMetadataSegments(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var kept: [UInt8] = [0xFF, 0xD8]
        var index = 2
        while index + 4 <= bytes.count {
            guard bytes[index] == 0xFF else { return nil }
            let marker = bytes[index + 1]
            if marker == 0xFF {
                index += 1
                continue
            }
            // Start of scan: the rest is the image.
            if marker == 0xDA { return Data(kept + bytes[index...]) }
            let end = index + 2 + (Int(bytes[index + 2]) << 8 | Int(bytes[index + 3]))
            guard end > index + 3, end <= bytes.count else { return nil }
            let metadata = (0xE0...0xEF).contains(marker) && !keptJPEGSegments.contains(marker) || marker == 0xFE
            if !metadata { kept += bytes[index..<end] }
            index = end
        }
        return nil
    }

    /// The PNG with only `keptPNGChunks`; nil when the bytes are not a PNG.
    static func withoutMetadataChunks(_ data: Data) -> Data? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let bytes = [UInt8](data)
        guard bytes.starts(with: signature) else { return nil }
        var kept = signature
        var index = 8
        while index + 12 <= bytes.count {
            let length = bytes[index..<index + 4].reduce(0) { $0 << 8 | Int($1) }
            let type = String(bytes: bytes[index + 4..<index + 8], encoding: .ascii) ?? ""
            let end = index + 12 + length
            guard end <= bytes.count else { return nil }
            if keptPNGChunks.contains(type) { kept += bytes[index..<end] }
            if type == "IEND" { return Data(kept) }
            index = end
        }
        return nil
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: return true
        default: return false
        }
    }
}

/// Voice clips go to the server as `audio/mp4` only (api #175). The
/// journal records AAC in an MPEG-4 container (`AudioRecorder`:
/// `kAudioFormatMPEG4AAC` into an `.m4a` file), which is that type, so a
/// clip is copied as it is.
public enum SharedSoundCheck {
    /// An MPEG-4 file opens with an `ftyp` box: 4 bytes of size, then "ftyp".
    public static func isMPEG4(_ data: Data) -> Bool {
        data.count >= 12 && data.dropFirst(4).prefix(4).elementsEqual("ftyp".utf8)
    }
}
