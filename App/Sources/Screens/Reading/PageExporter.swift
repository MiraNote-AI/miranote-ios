import MiraNoteKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// One choice row of the export sheet.
protocol ExportOption: CaseIterable, Identifiable, Hashable where ID == String {
    var label: String { get }
}

/// The file formats a page exports to (handoff screen 37).
enum ExportFormat: String, ExportOption {
    case png, jpg, pdf

    var id: String { rawValue }
    var label: String { rawValue.uppercased() }

    var contentType: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .pdf: return .pdf
        }
    }

    /// Photos takes images, not documents.
    var savesToPhotos: Bool { self != .pdf }
}

/// Render density: the page is laid out in points and drawn at a scale.
enum ExportQuality: String, ExportOption {
    case standard, high, original

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// The most pixels Original renders (about 96 MB as RGBA): a long page
    /// at 4x would otherwise run to hundreds of megabytes.
    static let originalPixelBudget: CGFloat = 24_000_000

    /// The scale a page of `size` points renders at: 2x, 3x, and for
    /// Original 4x -- less on a page too long for the pixel budget, as far
    /// down as it takes to stay inside it.
    func scale(for size: CGSize) -> CGFloat {
        switch self {
        case .standard: return 2
        case .high: return 3
        case .original:
            let area = max(size.width * size.height, 1)
            return min(4, (Self.originalPixelBudget / area).squareRoot())
        }
    }
}

/// How a PDF holds the long page: as one tall page, or cut into A4-shaped
/// pages for printing -- the optional format crop. The canvas itself is
/// always one long page.
enum PDFLayout: String, ExportOption {
    case longPage, a4Pages

    var id: String { rawValue }
    var label: String { self == .longPage ? "One long page" : "A4 pages" }
}

enum PageExporter {
    /// The long page as an image: sound markers hidden (a speaker nobody can
    /// tap reads as broken -- v2.1).
    @MainActor static func render(_ memory: Memory, quality: ExportQuality) -> UIImage? {
        let renderer = ImageRenderer(
            content: StaticPageView(memory: memory, designWidth: MiraNoteConfig.pageWidth, showsSound: false)
        )
        renderer.scale = quality.scale(for: CGSize(
            width: MiraNoteConfig.pageWidth,
            height: StaticPageView.contentHeight(of: memory)
        ))
        return renderer.uiImage
    }

    static func data(from image: UIImage, format: ExportFormat, pdfLayout: PDFLayout = .longPage) -> Data? {
        switch format {
        case .png: return image.pngData()
        case .jpg: return opaque(image).jpegData(compressionQuality: 0.9)
        case .pdf: return pdf(from: image, layout: pdfLayout)
        }
    }

    /// JPG has no alpha: the backdrop's transparent rounded corners would
    /// encode black. Flatten onto the app's screen color first.
    private static func opaque(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            UIColor(PageColor.paper).setFill()
            context.fill(CGRect(origin: .zero, size: image.size))
            image.draw(at: .zero)
        }
    }

    /// The PDF format's largest page side (ISO 32000: 14,400 units).
    static let maxPDFPageSide: CGFloat = 14_400

    /// PDF pages are sized in points, so the drawn image keeps its full pixel
    /// density. A4 pages share the long page's width; the last page is
    /// partly empty rather than stretched. A long page taller than the PDF
    /// limit is scaled down to fit, keeping its shape.
    private static func pdf(from image: UIImage, layout: PDFLayout) -> Data {
        let size = image.size
        switch layout {
        case .longPage:
            let fit = min(1, maxPDFPageSide / max(size.height, 1))
            let page = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
            return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
                context.beginPage()
                image.draw(in: page)
            }
        case .a4Pages:
            let pageHeight = size.width * 2.squareRoot()
            // Renders round their height up to whole pixels, so content that
            // fits N pages can overrun by a fraction of a point; under a point
            // of overrun gets no page of its own (it would print blank).
            let pageCount = max(1, Int(((size.height - 1) / pageHeight).rounded(.up)))
            let bounds = CGRect(x: 0, y: 0, width: size.width, height: pageHeight)
            return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
                for index in 0..<pageCount {
                    context.beginPage()
                    image.draw(at: CGPoint(x: 0, y: -CGFloat(index) * pageHeight))
                }
            }
        }
    }

    /// "Lunch by the river" -> "Lunch-by-the-river.png"; an untitled page
    /// gets a generic name instead of an empty one.
    static func fileName(title: String, format: ExportFormat) -> String {
        let slug = title
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { partial, char in
                if char != "-" || partial.last != "-" { partial.append(char) }
            }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "\(slug.isEmpty ? "MiraNote-page" : slug).\(format.rawValue)"
    }
}
