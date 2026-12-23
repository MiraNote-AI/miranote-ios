import XCTest

/// The writing's two mics as the writer meets them (#292): the block's mic
/// on the block's edge and the chat box's own.
final class WritingMicsUITests: TextToolUITestCase {
    private var field: XCUIElement { any("canvas.textEditor") }
    private var blockMic: XCUIElement { app.buttons["block.mic"] }
    private var boxMic: XCUIElement { app.buttons["style.mic"] }

    private func startWriting(_ words: String) {
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
    }

    /// The mock transcriber takes `milliseconds`: a take's words stay on
    /// their way.
    private func relaunch(transcribingFor milliseconds: Int) {
        app.terminate()
        app.launchArguments += ["-TRANSCRIBE_DELAY", "\(milliseconds)"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
    }

    private func waitForEnabled(_ element: XCUIElement) -> Bool {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        return XCTWaiter().wait(for: [enabled], timeout: 3) == .completed
    }

    /// How far the mic's ink stands off the page, 0-255: the darkest pixel
    /// of `area` (points from the mic's centre) against its target's corner.
    private func inkContrast(_ mic: XCUIElement, in area: CGRect) -> Double {
        Thread.sleep(forTimeInterval: 0.5)
        let shot = mic.screenshot().image
        guard let image = shot.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        let scale = CGFloat(image.width) / shot.size.width
        func green(_ column: Int, _ row: Int) -> Double { Double(pixels[(row * image.width + column) * 4 + 1]) }
        let box = area.offsetBy(dx: shot.size.width / 2, dy: shot.size.height / 2)
        var darkest = 255.0
        for row in Int(box.minY * scale)..<Int(box.maxY * scale) {
            for column in Int(box.minX * scale)..<Int(box.maxX * scale) {
                darkest = min(darkest, green(column, row))
            }
        }
        return green(Int(scale), Int(scale)) - darkest
    }

    /// The block mic's ink disc, beside its icon.
    private var discArea: CGRect { CGRect(x: -13, y: -2, width: 3, height: 4) }
    /// The box mic's icon.
    private var iconArea: CGRect { CGRect(x: -9, y: -9, width: 18, height: 18) }
    /// A held mic is drawn at 0.35 on top of the disabled style (about half):
    /// under this share of its ink at rest, which the style alone never is.
    private let heldInk = 0.3

    // MARK: The other mic waits

    /// While one writing mic's take listens, the other mic waits --
    /// disabled and dimmed, so VoiceOver reads it as dimmed. Once the take
    /// is finished, its words on their way, the other mic is back.
    func testWhileOneMicListensTheOtherWaits() {
        relaunch(transcribingFor: 3000)
        startWriting("we walked")
        XCTAssertTrue(blockMic.waitForExistence(timeout: 5))
        XCTAssertTrue(blockMic.isEnabled, "the block's mic at rest")
        XCTAssertTrue(boxMic.isEnabled, "the box's mic at rest")
        let boxAtRest = inkContrast(boxMic, in: iconArea)
        let blockAtRest = inkContrast(blockMic, in: discArea)

        app.startTake("block.mic")
        XCTAssertFalse(boxMic.isEnabled, "the box's mic waits while the block's take listens")
        XCTAssertLessThan(inkContrast(boxMic, in: iconArea), boxAtRest * heldInk, "the box's mic is dimmed")
        app.finishTake("block.mic")
        XCTAssertTrue(app.micWritingDown("block.mic").waitForExistence(timeout: 3))
        XCTAssertTrue(waitForEnabled(boxMic), "the box's mic is back once the block's take is finished")
        XCTAssertTrue(waitForField("==", "we walked Transcribed voice note (mock)", timeout: 8),
                      "the block's words land: \(fieldValue())")

        XCTAssertTrue(waitForEnabled(blockMic), "the block's mic at rest again")
        app.startTake("style.mic")
        XCTAssertFalse(blockMic.isEnabled, "the block's mic waits while the box's take listens")
        XCTAssertLessThan(inkContrast(blockMic, in: discArea), blockAtRest * heldInk, "the block's mic is dimmed")
        app.finishTake("style.mic")
        XCTAssertTrue(app.micWritingDown("style.mic").waitForExistence(timeout: 3))
        XCTAssertTrue(waitForEnabled(blockMic), "the block's mic is back once the box's take is finished")
    }

    // MARK: The block mic beside its block

    /// Drags `from` to `to`, both in window points, as a finger does.
    private func drag(from: CGPoint, to: CGPoint) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: from.x, dy: from.y))
            .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: to.x, dy: to.y)))
        Thread.sleep(forTimeInterval: 1)
    }

    /// The block written as `words`, written again from its menu, with its
    /// mic at rest.
    private func writeAgain(_ words: String) {
        app.letGoOfTheSelection()
        Thread.sleep(forTimeInterval: 1)
        editText(words)
        XCTAssertTrue(blockMic.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// A block as wide as the screen leaves its mic no room on either
    /// side: the mic sits above it, never over it.
    func testTheBlockMicSitsAboveABlockAsWideAsTheScreen() {
        write("lake")
        let block = app.staticTexts["lake"]
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        let screen = app.windows.firstMatch.frame
        // Its bottom corner handles, on the dashed frame 6 outside it. A
        // resize can stop short of the finger, so pull while a side has room.
        for _ in 0..<3 {
            var now = block.frame
            if now.maxX <= screen.maxX - 36 {
                drag(from: CGPoint(x: now.maxX + 6, y: now.maxY + 6), to: CGPoint(x: screen.maxX - 4, y: now.maxY + 6))
            }
            now = block.frame
            if now.minX >= 36 {
                drag(from: CGPoint(x: now.minX - 6, y: now.maxY + 6), to: CGPoint(x: 4, y: now.maxY + 6))
            }
        }
        let wide = block.frame
        XCTAssertLessThan(wide.minX, 36, "no room on the leading side: \(wide)")
        XCTAssertGreaterThan(wide.maxX, screen.maxX - 36, "no room on the trailing side: \(wide)")
        writeAgain("lake")
        let mic = blockMic.frame
        XCTAssertFalse(mic.intersects(wide), "the mic \(mic) is over the block \(wide)")
        XCTAssertLessThanOrEqual(mic.maxY, wide.minY, "above the block: \(mic), \(wide)")
        XCTAssertEqual(mic.midX, screen.maxX - 30, accuracy: 4, "at the screen's trailing edge: \(mic)")
    }

    /// A block moved to the screen's right edge leaves its mic no room
    /// there: the mic sits on the block's leading edge, halfway down,
    /// never over the block.
    func testTheBlockMicNeverSitsOverABlockAtTheRightEdge() {
        write("lake")
        let block = app.staticTexts["lake"]
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        let screen = app.windows.firstMatch.frame
        drag(from: CGPoint(x: block.frame.midX, y: block.frame.midY),
             to: CGPoint(x: screen.width * 0.78, y: screen.height * 0.3))
        writeAgain("lake")
        let words = field.frame, mic = blockMic.frame
        XCTAssertGreaterThan(words.maxX, screen.maxX, "the block runs past the right edge: \(words)")
        XCTAssertFalse(mic.intersects(words), "the mic \(mic) is over the block \(words)")
        XCTAssertLessThan(mic.midX, words.minX, "on the block's leading edge: \(mic), \(words)")
        XCTAssertEqual(mic.midY, words.midY, accuracy: 12, "halfway down the block")
        XCTAssertTrue(screen.contains(mic), "on the screen: \(mic)")
    }
}
