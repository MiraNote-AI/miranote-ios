import XCTest

// People's initials and the paywall's ticks are ink, not the accent: since
// Warm Light (#362) the accent is brick red, and a red avatar or tick reads
// as a warning. Read from the screen's pixels.

/// A screenshot's pixels in sRGB, addressed in points.
struct ScreenPixels {
    private let pixels: [UInt8]
    private let width: Int
    private let height: Int
    private let scale: CGFloat

    init(_ shot: XCUIScreenshot = XCUIScreen.main.screenshot()) {
        let image = shot.image.cgImage
        width = image?.width ?? 0
        height = image?.height ?? 0
        scale = width > 0 ? CGFloat(width) / shot.image.size.width : 1
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        if let image, let space = CGColorSpace(name: CGColorSpace.sRGB),
           let context = CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: width * 4, space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        pixels = buffer
    }

    /// Every pixel in `rect` (points) that `keep` accepts, as 0-255 RGB.
    func colors(in rect: CGRect, where keep: (CGPoint) -> Bool = { _ in true }) -> [[Int]] {
        var found: [[Int]] = []
        let minX = max(0, Int(rect.minX * scale)), maxX = min(width, Int(rect.maxX * scale))
        let minY = max(0, Int(rect.minY * scale)), maxY = min(height, Int(rect.maxY * scale))
        guard minX < maxX, minY < maxY else { return [] }
        for row in minY..<maxY {
            for column in minX..<maxX {
                let point = CGPoint(x: (CGFloat(column) + 0.5) / scale, y: (CGFloat(row) + 0.5) / scale)
                guard keep(point) else { continue }
                let index = (row * width + column) * 4
                found.append([Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2])])
            }
        }
        return found
    }

    /// The median of each channel.
    static func median(_ colors: [[Int]]) -> [Int] {
        guard !colors.isEmpty else { return [0, 0, 0] }
        return (0..<3).map { channel in colors.map { $0[channel] }.sorted()[colors.count / 2] }
    }

    /// How far a color is from grey: its highest channel less its lowest.
    static func chroma(_ color: [Int]) -> Int { (color.max() ?? 0) - (color.min() ?? 0) }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    static func luminance(_ color: [Int]) -> Double {
        let linear = color.map { value -> Double in
            let channel = Double(value) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    /// A round avatar's fill: the median of a ring between its initial and
    /// its edge.
    func avatarFill(_ circle: CGRect) -> [Int] {
        let center = CGPoint(x: circle.midX, y: circle.midY), radius = circle.width / 2
        return Self.median(colors(in: circle) { point in
            let distance = hypot(point.x - center.x, point.y - center.y)
            return distance > radius * 0.6 && distance < radius * 0.88
        })
    }
}

extension SharedReportBlockUITests {
    /// An ink avatar: dark and grey (ink #2B2925 reads chroma 6), where the
    /// accent #A9483F reads chroma 106.
    private func assertInk(_ fill: [Int], _ who: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(ScreenPixels.chroma(fill), 20, "\(who)'s avatar is grey, not the accent: \(fill)",
                                 file: file, line: line)
        XCTAssertLessThan(ScreenPixels.luminance(fill), 0.05, "\(who)'s avatar is dark: \(fill)",
                          file: file, line: line)
    }

    // The members list and Settings > Blocked people draw each person's
    // initial on ink.
    func testPeopleAvatarsAreInkNotTheAccent() {
        launch(["-SHARED-CREW", "editor", "-SHARED-BLOCKED-SAM"])
        openLisbon()
        openMembers()
        let ann = any("shared.member.Ann")
        XCTAssertTrue(ann.waitForExistence(timeout: 5))
        sleep(1)
        // The avatar leads the row, at its top.
        let row = ann.frame
        assertInk(ScreenPixels().avatarFill(CGRect(x: row.minX, y: row.minY, width: 34, height: 34)), "Ann")

        app.terminate()
        launch(["-SHARED-CREW", "editor", "-SHARED-BLOCKED-SAM"])
        openBlockedPeople()
        let sam = any("settings.blocked.Sam")
        XCTAssertTrue(sam.waitForExistence(timeout: 8))
        sleep(1)
        // 12 before the name, centered on it.
        let name = sam.frame
        let circle = CGRect(x: name.minX - 12 - 34, y: name.midY - 17, width: 34, height: 34)
        assertInk(ScreenPixels().avatarFill(circle), "Sam")
    }
}
