import MiraNoteKit
import UIKit

/// Where the photo editor's cut-out preview (#314) is lifted: on this
/// phone, by the Vision matte a plain Cutout uses, or nowhere -- never the
/// server, so it asks no consent and spends no AI quota. When this build
/// sends plain cutouts to the server (`LiveImageStudioService.cutsLocally`
/// false, the consent wrapper's `localCutout` off), there is no preview.
enum CutoutPreviewMatte {
    static var current: ForegroundMatte? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") { return UITestPreviewMatte.chosen }
        #endif
        let live = ServiceContainer.live.imageStudio as? LiveImageStudioService
        return live?.cutsLocally == true ? VisionForegroundMatte() : nil
    }
}

#if DEBUG
/// -UITEST: no preview unless `-CUTOUT_PREVIEW stub` asks for this stand-in
/// (Vision's lift is not something a test can count on in the simulator)
/// or `-CUTOUT_PREVIEW vision` for the real one. The stand-in finds no
/// subject in a photo of one flat color, as Vision finds none on a flat
/// backdrop; otherwise it lifts the middle of the photo.
struct UITestPreviewMatte: ForegroundMatte {
    static var chosen: ForegroundMatte? {
        switch UserDefaults.standard.string(forKey: "CUTOUT_PREVIEW") {
        case "stub": return UITestPreviewMatte()
        case "vision": return VisionForegroundMatte()
        default: return nil
        }
    }

    func removeBackground(_ image: Data) throws -> Data {
        guard let photo = UIImage(data: image)?.cgImage else { throw ForegroundMatteError.undecodable }
        guard !Self.isFlat(photo) else { throw ForegroundMatteError.noSubject }
        let size = CGSize(width: photo.width, height: photo.height)
        let side = min(size.width, size.height) * 0.6
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            context.cgContext.addEllipse(in: CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2,
                                                    width: side, height: side))
            context.cgContext.clip()
            UIImage(cgImage: photo).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Every pixel alike, read at 8 x 8.
    private static func isFlat(_ image: CGImage) -> Bool {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return true }
        let first = Array(pixels[0..<4])
        return stride(from: 0, to: pixels.count, by: 4).allSatisfy { Array(pixels[$0..<$0 + 4]) == first }
    }
}
#endif
