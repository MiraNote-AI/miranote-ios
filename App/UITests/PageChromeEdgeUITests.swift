import XCTest

/// The white and glass parts that float over the page keep an edge on a
/// light page (#354): the text tools' tray, Back and chips, the "Ask Mira
/// to refine..." box, the Rewrite tray, the block mic's take and the voice
/// marker's "tap to play". On sand (a new page's color) and on Paper their
/// light rims read 1.1-1.4:1; each edge must read 3:1 against the page
/// beside it, read from the screen's pixels.
final class PageChromeEdgeUITests: TextToolUITestCase {
    private static let need = 3.0
    /// The page's color, for the failure messages.
    private var page = "sand"

    /// Every part is read and reported, not only the first that fails.
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
    }

    func testTheTextToolsKeepAnEdgeOnSand() {
        checkTheTextTools()
    }

    func testTheTextToolsKeepAnEdgeOnPaper() {
        wear("#F6F4E8", named: "Paper")
        checkTheTextTools()
    }

    func testTheTakeAndTheVoiceMarkerKeepAnEdgeOnSand() {
        checkTheTakeAndTheMarker()
    }

    func testTheTakeAndTheVoiceMarkerKeepAnEdgeOnPaper() {
        wear("#F6F4E8", named: "Paper")
        checkTheTakeAndTheMarker()
    }

    // MARK: Steps

    /// The page put on a swatch from the Background tool.
    private func wear(_ hex: String, named name: String) {
        page = name
        app.openBackgroundRow("color")
        let dot = app.buttons["background.color.\(hex)"]
        XCTAssertTrue(dot.waitForExistence(timeout: 5))
        dot.tap()
        XCTAssertTrue(dot.waitForSelection(), "the page wears \(hex)")
        app.closeBackground()
    }

    private func startWriting(_ words: String) {
        app.buttons["mode.text"].tap()
        let field = any("canvas.textEditor")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
    }

    /// A part's box: `half` above and below `midY`, crossed at `across`.
    private func box(across: CGFloat, midY: CGFloat, half: CGFloat) -> CGRect {
        CGRect(x: across - 0.5, y: midY - half, width: 1, height: 2 * half)
    }

    private func checkTheTextTools() {
        startWriting("Lunch by the lake")
        XCTAssertTrue(app.buttons["style.ai"].waitForExistence(timeout: 5))
        settle()
        var pixels = EdgePixels()
        // The tool bar's tray (36 tall), between Rewrite and Align, and
        // Back, a 36 pt disc.
        let rewrite = app.buttons["style.ai"].frame, align = app.buttons["style.align"].frame
        check(pixels, "the text tool tray", box(across: (rewrite.midX + align.midX) / 2, midY: rewrite.midY, half: 18))
        let back = app.buttons["keyboard.done"].frame
        check(pixels, "Back", box(across: back.midX, midY: back.midY, half: 18))
        // The "Ask Mira to refine..." box (54 tall), centred on its field.
        let ask = any("writing.ask").frame
        check(pixels, "the Ask Mira box", box(across: ask.midX, midY: ask.midY, half: 27))

        app.openTextRow("style.size")
        settle()
        pixels = EdgePixels()
        for size in ["S", "L"] {
            let chip = app.buttons["style.size.\(size)"]
            XCTAssertFalse(chip.isSelected, "a new block is M")
            check(pixels, "the size chip \(size)", chip.frame)
        }

        app.openTextRow("style.font")
        settle()
        pixels = EdgePixels()
        let futura = app.buttons["style.font.Futura"]
        XCTAssertTrue(futura.waitForExistence(timeout: 5))
        XCTAssertFalse(futura.isSelected)
        // The cell's chip is 35 tall.
        check(pixels, "the font chip Futura", box(across: futura.frame.midX, midY: futura.frame.midY, half: 17.5))

        app.openTextRow("style.ai")
        settle()
        pixels = EdgePixels()
        // The Rewrite tray (40 tall), through its first chip's middle.
        let original = app.buttons["style.ai.original"].frame
        check(pixels, "the Rewrite tray", box(across: original.midX, midY: original.midY, half: 20))
    }

    private func checkTheTakeAndTheMarker() {
        startWriting("Lunch")
        app.startTake("block.mic")
        settle(0.6)
        // The take's capsule, 54 tall, centered on its waveform.
        let listening = any("block.mic.listening").frame
        check(EdgePixels(), "the block mic's take", box(across: listening.midX, midY: listening.midY, half: 27))
        app.finishTake("block.mic")
        XCTAssertTrue(app.micAtRest("block.mic", timeout: 8))

        app.backToTextRow()
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.buttons["mode.voice"].waitForExistence(timeout: 5))
        app.buttons["mode.voice"].tap()
        let record = app.buttons["recorder.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        record.tap()
        let stop = app.buttons["recorder.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        sleep(1)
        stop.tap()
        let keep = app.buttons["recorder.keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))
        let marker = any("sound.tapToPlay")
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        settle()
        check(EdgePixels(), "the voice marker's tap to play", marker.frame)
    }

    private func settle(_ seconds: TimeInterval = 1) {
        Thread.sleep(forTimeInterval: seconds)
    }

    /// The part's top and bottom edges, crossed at the box's middle: each
    /// must read `need` against the page just outside it.
    private func check(_ pixels: EdgePixels, _ part: String, _ box: CGRect,
                       file: StaticString = #filePath, line: UInt = #line) {
        let top = pixels.edge(across: box.midX, at: box.minY, outward: -1)
        let bottom = pixels.edge(across: box.midX, at: box.maxY, outward: 1)
        XCTAssertGreaterThanOrEqual(
            min(top, bottom), Self.need,
            "\(part) on \(page): its edge reads \(String(format: "%.2f", top)) above and "
                + "\(String(format: "%.2f", bottom)) below", file: file, line: line)
    }
}

/// A screenshot's pixels in sRGB, addressed in points.
private struct EdgePixels {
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

    /// The median color of one pixel row, 1 pt wide around `across`.
    private func color(row: Int, across: CGFloat) -> [Int] {
        let left = max(0, Int((across - 0.5) * scale))
        let right = min(width, max(left + 1, Int((across + 0.5) * scale)))
        guard row >= 0, row < height, left < right else { return [0, 0, 0] }
        let colors = (left..<right).map { column -> [Int] in
            let index = (row * width + column) * 4
            return [Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2])]
        }
        return (0..<3).map { channel in colors.map { $0[channel] }.sorted()[colors.count / 2] }
    }

    private static func luminance(_ color: [Int]) -> Double {
        let linear = color.map { value -> Double in
            let channel = Double(value) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private static func contrast(_ lhs: [Int], _ rhs: [Int]) -> Double {
        let (high, low) = (max(luminance(lhs), luminance(rhs)), min(luminance(lhs), luminance(rhs)))
        return (high + 0.05) / (low + 0.05)
    }

    /// The edge at `edgeY` (points), crossed at `across`: the page is the
    /// median of the rows 2.5-4 pt outside it (`outward` -1 is up), the
    /// edge the row from 0.67 pt outside to 1.67 pt inside that differs
    /// most from it.
    func edge(across: CGFloat, at edgeY: CGFloat, outward: CGFloat) -> Double {
        let outside = stride(from: 2.5, through: 4, by: 1 / scale)
            .map { color(row: Int((edgeY + outward * $0) * scale), across: across) }
        let page = (0..<3).map { channel in outside.map { $0[channel] }.sorted()[outside.count / 2] }
        return stride(from: -0.67, through: 1.67, by: 1 / scale)
            .map { Self.contrast(color(row: Int((edgeY - outward * $0) * scale), across: across), page) }
            .max() ?? 1
    }
}
