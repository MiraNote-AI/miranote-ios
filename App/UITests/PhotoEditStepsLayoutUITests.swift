import XCTest

// #314 review follow-ups for the photo editor's layout over the canvas,
// on PhotoEditStepsUITests' helpers: the Cutout preview row keeps the
// sheet where dev's ends (follow-up 1), and the canvas's selection chrome
// does not show through the editor (follow-up 2).

// MARK: Follow-up 1: the Cutout preview row and the tool bar

extension PhotoEditStepsUITests {
    /// The Cutout preview row grows the Photo Editing sheet; the photo above
    /// gives up the room, so the sheet ends where it ends without the row,
    /// above the tool bar (it slid about 15 pt under it).
    func testTheCutoutPreviewKeepsTheSheetAboveTheToolBar() {
        assertTheSheetClearsTheToolBar(textSize: "default", [])
    }

    /// The same at the app's largest text size (Settings > Text size, 125%).
    func testTheCutoutPreviewKeepsTheSheetAboveTheToolBarAtTheLargestTextSize() {
        assertTheSheetClearsTheToolBar(textSize: "largest", ["-miranote.settings.textScale", "<real>1.25</real>"])
    }

    /// The sheet docks to the canvas card's foot, which dev keeps 7.5 pt
    /// clear of the tool bar on screen. The accessibility frames are not
    /// the drawn edges: the sheet's reaches 3 pt past the card's foot (the
    /// debug probe's board frame) and each tool's 8 pt above the drawn bar
    /// (its hit area), so even dev's sheet reads as overlapping the tools.
    /// Dev's sheet without the row is the reference: with the row the
    /// sheet's frame ends exactly there, and the photo gave up the room.
    private func assertTheSheetClearsTheToolBar(textSize: String, _ arguments: [String]) {
        launch(["-SAMPLE_SHAPES", "-CUTOUT_PREVIEW", "stub"] + arguments)
        add([0])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8))
        let sheet = any("photo.sheet")
        let stage = any("photo.lifted")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let board = canvasState()["board"] as? [Double] ?? []
        let cardFoot = (board.first ?? 0) + (board.last ?? 0)
        let toolTop = app.buttons["mode.image"].frame.minY
        let before = sheet.frame, stageBefore = stage.frame
        print("FOLLOWUP1 \(textSize) screen \(app.frame.size) card foot \(cardFoot) tool frame top \(toolTop);",
              "no row: sheet \(before) stage \(stageBefore)")

        app.buttons["photo.tile.cutout"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        let after = sheet.frame
        print("FOLLOWUP1 \(textSize) with the row: sheet \(after) stage \(stage.frame)")
        shot("314-6-cutout-step-\(Int(app.frame.width))x\(Int(app.frame.height))-\(textSize)-text")
        XCTAssertGreaterThan(after.height, before.height, "the preview row grew the sheet")
        XCTAssertEqual(after.maxY, before.maxY, accuracy: 1,
                       "the sheet ends where dev's ends without the row, not further under the tool bar")
        XCTAssertLessThan(stage.frame.height, stageBefore.height, "the photo gave up the room")
    }

    // MARK: Follow-up 2: the canvas's selection chrome under the editor

    /// The photo Add placed stays selected under the photo editor, as dev's
    /// Add leaves it, but its selection chrome does not show through: a
    /// white corner dot sat beside the lifted photo (about (80, 168) pt on
    /// a 17 Pro, the placed photo's top-left handle).
    func testTheSelectionChromeDoesNotShowThroughTheEditor() {
        launch(["-SAMPLE_SHAPES", "-CUTOUT_PREVIEW", "stub"])
        add([0])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8))
        app.buttons["photo.tile.cutout"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        let state = canvasState()
        let placed = images(state).first?["id"] as? String
        XCTAssertNotNil(placed)
        XCTAssertEqual(state["selected"] as? String, placed, "the photo Add placed stays selected")

        let photo = photos.firstMatch.frame
        let corners = [CGPoint(x: photo.minX, y: photo.minY), CGPoint(x: photo.maxX, y: photo.minY),
                       CGPoint(x: photo.minX, y: photo.maxY), CGPoint(x: photo.maxX, y: photo.maxY)]
        let screenshot = XCUIScreen.main.screenshot()
        let dots = corners.map { Self.handleDotPixels(around: $0, in: screenshot) }
        print("FOLLOWUP2 placed photo \(photo); handle-white pixels at its corners \(dots)")
        shot("314-6-cutout-step-1-pick-walk-402x874")
        for (corner, count) in zip(corners, dots) {
            XCTAssertLessThan(count, 20, "a selection dot shows through the editor at \(corner)")
        }
    }

    /// Pixels of a selection handle's fill (`Palette.warmWhite`, #FFFDF8)
    /// within 8 pt of `point`: a 10 pt dot is several hundred at 3x;
    /// nothing else near a photo's corner is that colour.
    static func handleDotPixels(around point: CGPoint, in shot: XCUIScreenshot) -> Int {
        guard let image = shot.image.cgImage else { return 0 }
        let scale = CGFloat(image.width) / shot.image.size.width
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let area = CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)
        var count = 0
        for row in max(0, Int(area.minY * scale))..<min(height, Int(area.maxY * scale)) {
            for column in max(0, Int(area.minX * scale))..<min(width, Int(area.maxX * scale)) {
                let index = (row * width + column) * 4
                if abs(Int(pixels[index]) - 255) <= 2, abs(Int(pixels[index + 1]) - 253) <= 2,
                   abs(Int(pixels[index + 2]) - 248) <= 2 { count += 1 }
            }
        }
        return count
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory)
                .appendingPathComponent("\(name).png"))
        }
    }
}
