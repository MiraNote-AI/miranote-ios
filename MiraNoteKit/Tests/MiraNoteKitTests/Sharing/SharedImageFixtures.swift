import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images and a voice clip for the shared copy's tests, made in code.
enum SharedImageFixtures {
    /// A 64 x 48 JPEG shown turned (orientation 6) that carries every
    /// metadata block a phone photo can: GPS, EXIF, TIFF (camera make and
    /// model), IPTC (a city) and an XMP packet.
    static func jpegWithEveryMetadataBlock() -> Data {
        let image = picture(width: 64, height: 48, alpha: false)
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 38.7139, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 9.1394, kCGImagePropertyGPSLongitudeRef: "W"
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:00:00",
                kCGImagePropertyExifLensModel: "Fixture lens"
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "TestMaker", kCGImagePropertyTIFFModel: "TestCam"
            ],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "Lisbon"]
        ]
        let first = encode(image, type: .jpeg, properties: properties)
        // The same, with an XMP tag added to the metadata it now has.
        guard let source = CGImageSourceCreateWithData(first as CFData, nil),
              let read = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let metadata = CGImageMetadataCreateMutableCopy(read) else { return first }
        CGImageMetadataSetValueWithPath(metadata, nil, "xmp:CreatorTool" as CFString, "Fixture Tool" as CFString)
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return first }
        CGImageDestinationAddImageAndMetadata(destination, image, metadata,
                                              [kCGImagePropertyOrientation: 6] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : first
    }

    /// A 40 x 30 PNG, see-through at one corner when `alpha`.
    static func png(alpha: Bool, red: CGFloat = 0.9) -> Data {
        encode(picture(width: 40, height: 30, alpha: alpha, red: red), type: .png, properties: [:])
    }

    /// What `AVAudioRecorder` writes for AAC in `.m4a` begins with: an
    /// `ftyp` box naming the M4A brand.
    static let mpeg4Audio: Data = {
        var bytes: [UInt8] = [0, 0, 0, 0x18]
        bytes += Array("ftypM4A ".utf8) + [0, 0, 0, 0] + Array("M4A mp42".utf8)
        bytes += Array(repeating: 0x42, count: 64)
        return Data(bytes)
    }()

    static func properties(_ data: Data) -> [CFString: Any]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    }

    static func decodes(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }

    /// Whether the image carries the fixture's XMP tag, or any XMP tag.
    static func hasXMPTag(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return false }
        if CGImageMetadataCopyTagWithPath(metadata, nil, "xmp:CreatorTool" as CFString) != nil { return true }
        let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []
        return tags.contains { tag in
            (CGImageMetadataTagCopyNamespace(tag) as String?) == "http://ns.adobe.com/xap/1.0/"
        }
    }

    /// The file's own blocks in order: a JPEG's segments before its image
    /// data ("APP1", "DQT", "SOF0", ...), or a PNG's chunk types.
    static func blocks(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            var types: [String] = []
            var index = 8
            while index + 12 <= bytes.count {
                let length = bytes[index..<index + 4].reduce(0) { $0 << 8 | Int($1) }
                types.append(String(bytes: bytes[index + 4..<index + 8], encoding: .ascii) ?? "")
                index += 12 + length
            }
            return types
        }
        var names: [String] = []
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF, bytes[index + 1] != 0xDA {
            let marker = bytes[index + 1]
            switch marker {
            case 0xE0...0xEF: names.append("APP\(marker - 0xE0)")
            case 0xDB: names.append("DQT")
            case 0xC4: names.append("DHT")
            case 0xDD: names.append("DRI")
            case 0xFE: names.append("COM")
            case 0xC0...0xCF: names.append("SOF\(marker - 0xC0)")
            default: names.append(String(format: "FF%02X", marker))
            }
            index += 2 + (Int(bytes[index + 2]) << 8 | Int(bytes[index + 3]))
        }
        return names
    }

    private static func picture(width: Int, height: Int, alpha: Bool, red: CGFloat = 0.9) -> CGImage {
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)!
        context.setFillColor(CGColor(red: red, green: 0.7, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 3))
        if alpha { context.clear(CGRect(x: width - 8, y: height - 8, width: 8, height: 8)) }
        return context.makeImage()!
    }

    private static func encode(_ image: CGImage, type: UTType, properties: [CFString: Any]) -> Data {
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return output as Data
    }
}
