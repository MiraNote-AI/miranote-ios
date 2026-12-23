import XCTest

/// #314: photos an Add, the system picker or the camera placed open in the
/// photo editor, one at a time in pick order, with Skip editing on every
/// step. They are placed first, exactly as Add placed them before; Skip
/// editing only closes the editor. The Cutout step previews the subject a
/// plain Cutout lifts. A placed photo long-pressed open is one photo, no
/// walk and no Skip editing.
final class PhotoEditStepsUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Where dev's Add (origin/dev 2d02c26b) puts Recents samples 0, 1 and 2
    /// on a blank page: center and size in page points, from its debug
    /// probe on an iPhone 17 Pro (iOS 26.5).
    private static let devAddFrames: [[Double]] = [
        [152, 145, 170, 170],
        [180, 375, 170, 170],
        [208, 605, 170, 170]
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.image"].waitForExistence(timeout: 5))
        app.buttons["mode.image"].tap()
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private var photos: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "element.image")
    }

    private var skip: XCUIElement { app.buttons["photo.skip"] }
    private var editorUp: XCUIElement { app.buttons["photo.filter.bw"] }
    private var preview: XCUIElement { any("photo.cutout.preview") }

    private func canvasState() -> [String: Any] {
        let probe = app.descendants(matching: .any).matching(identifier: "debug.state")
            .matching(NSPredicate(format: "label CONTAINS '\"scene\":\"canvas\"'")).firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        return (try? JSONSerialization.jsonObject(with: Data(probe.label.utf8)) as? [String: Any]) ?? [:]
    }

    private func images(_ state: [String: Any]) -> [[String: Any]] {
        (state["elements"] as? [[String: Any]] ?? []).filter { $0["kind"] as? String == "image" }
    }

    private func imageIDs() -> [String] {
        images(canvasState()).compactMap { $0["id"] as? String }
    }

    /// Picks these Recents photos, in this order, and taps Add.
    private func add(_ picks: [Int]) {
        let library = app.buttons["image.library.open"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        XCTAssertTrue(any("image.library.photo.0").waitForExistence(timeout: 5))
        for pick in picks { any("image.library.photo.\(pick)").tap() }
        app.buttons["image.composer.add"].tap()
    }

    private func expectEditor(on id: String?, step: String, _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8), message, file: file, line: line)
        let state = canvasState()
        XCTAssertEqual(state["photoEditing"] as? String, id, message, file: file, line: line)
        XCTAssertEqual(state["photoStep"] as? String, step, message, file: file, line: line)
    }

    func testOnePickOpensTheEditorWithSkipEditing() {
        launch()
        add([3])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8), "the pick lands in the photo editor")
        XCTAssertEqual(photos.count, 1, "placed before the editor opened")
        expectEditor(on: imageIDs().first, step: "1/1", "on the pick")
        XCTAssertTrue(skip.exists, "Skip editing is offered")
        XCTAssertEqual(skip.label, "Skip editing")
        XCTAssertFalse(app.staticTexts["Photo 1 of 1"].exists, "one photo: no position")
        XCTAssertEqual(app.buttons["nav.leading"].label, "Cancel")
        XCTAssertEqual(app.buttons["nav.trailing"].label, "Done")

        skip.tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5), "Skip editing returns to the page")
        XCTAssertFalse(editorUp.exists)
        XCTAssertEqual(app.buttons["nav.trailing"].label, "Save")
        XCTAssertTrue(app.buttons["nav.trailing"].isEnabled)
        let state = canvasState()
        XCTAssertEqual(images(state).count, 1)
        XCTAssertEqual(state["undoDepth"] as? Int, 1, "the Add's one step, nothing else")
        XCTAssertEqual(state["photoStep"] as? String, "")
    }

    /// Done keeps a photo as it is and opens the next, in pick order; Done
    /// on the last one returns to the page.
    func testThreePicksStepOneAtATimeWithDone() {
        launch()
        add([0, 1, 2])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8))
        XCTAssertEqual(photos.count, 3, "all three are placed before the editor opens")
        let ids = imageIDs()
        XCTAssertEqual(ids.count, 3)
        for position in 1...3 {
            XCTAssertTrue(app.staticTexts["Photo \(position) of 3"].waitForExistence(timeout: 5),
                          "the sheet says where the walk is")
            expectEditor(on: ids[position - 1], step: "\(position)/3", "photo \(position) in pick order")
            XCTAssertTrue(skip.isHittable, "Skip editing on step \(position)")
            app.buttons["nav.trailing"].tap()
        }
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5), "Done on the last photo closes the editor")
        XCTAssertFalse(editorUp.exists)
        XCTAssertEqual(photos.count, 3)
        XCTAssertEqual(canvasState()["undoDepth"] as? Int, 1, "Done added no step")
    }

    /// Skip editing at the first photo leaves all three exactly where
    /// dev's Add put them, one undo step for the batch, the last selected.
    func testSkipEditingAtTheFirstLeavesThePicksAsAddPlacedThem() {
        launch()
        add([0, 1, 2])
        XCTAssertTrue(app.staticTexts["Photo 1 of 3"].waitForExistence(timeout: 8))
        skip.tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5), "one tap and back on the page")
        XCTAssertFalse(editorUp.exists, "the other two never open")

        let state = canvasState()
        let placed = images(state)
        XCTAssertEqual(placed.count, 3)
        let frames = placed.map { image in ["x", "y", "w", "h"].map { (image[$0] as? Double) ?? -1 } }
        XCTAssertEqual(frames, Self.devAddFrames, "the same spots and sizes as dev's Add")
        XCTAssertEqual(placed.map { $0["filter"] as? String }, ["", "", ""], "nothing applied")
        XCTAssertEqual(state["undoDepth"] as? Int, 1, "one undo step for the Add")
        XCTAssertEqual(state["selected"] as? String, placed.last?["id"] as? String, "the last one selected (F10A)")

        app.buttons["editor.undo"].tap()
        XCTAssertEqual(photos.count, 0, "one Undo takes the whole Add back, as before")
    }

    /// Cancel on photo 2 puts that photo back and moves on; photo 1 keeps
    /// the filter Done kept, photo 3 opens, and no Undo or Cancel in the
    /// walk takes back the Add.
    func testCancelOnTheSecondKeepsTheOthersAndTheFirstsEdits() {
        launch()
        add([0, 1, 2])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8))
        let ids = imageIDs()

        app.buttons["photo.filter.bw"].tap()
        XCTAssertTrue(app.buttons["photo.filter.bw"].isSelected)
        app.buttons["nav.trailing"].tap()

        expectEditor(on: ids[1], step: "2/3", "Done moved on to photo 2")
        XCTAssertFalse(app.buttons["editor.undo"].isEnabled, "nothing of this visit to undo: never the Add")
        app.buttons["photo.filter.warm"].tap()
        XCTAssertTrue(app.buttons["photo.filter.warm"].isSelected)
        app.buttons["photo.undo"].tap()
        XCTAssertFalse(app.buttons["photo.filter.warm"].isSelected, "Undo took back this visit's filter")
        XCTAssertFalse(app.buttons["photo.undo"].isEnabled, "and stops there")
        XCTAssertFalse(app.buttons["editor.undo"].isEnabled)
        XCTAssertEqual(photos.count, 3, "Undo never took the Add back")
        app.buttons["photo.filter.warm"].tap()
        app.buttons["nav.leading"].tap()

        expectEditor(on: ids[2], step: "3/3", "Cancel moved on to photo 3")
        app.buttons["nav.trailing"].tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5))

        let placed = images(canvasState())
        XCTAssertEqual(placed.compactMap { $0["id"] as? String }, ids, "all three are still on the page")
        XCTAssertEqual(placed.map { $0["filter"] as? String }, ["bw", "", ""],
                       "photo 1 kept its edit; Cancel put photo 2 back")
    }

    /// The camera's photo lands and opens in the editor (the -CAMERA_COVER
    /// stand-in: the simulator has no camera).
    func testACameraPhotoOpensInTheEditor() {
        launch(["-CAMERA_COVER"])
        let camera = app.buttons["image.camera.open"]
        XCTAssertTrue(camera.waitForExistence(timeout: 5))
        camera.tap()
        let use = app.buttons["camera.stub.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 5), "the camera is up")
        use.tap()
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8), "the photo lands in the editor")
        XCTAssertEqual(photos.count, 1)
        expectEditor(on: imageIDs().first, step: "1/1", "on the camera photo")
        XCTAssertTrue(skip.exists)
        skip.tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5))
        XCTAssertEqual(photos.count, 1)
    }

    /// Limited access: a photo put on the page through the system picker
    /// opens in the editor too.
    func testASystemPickerPickOpensInTheEditor() {
        launch(["-PHOTOS-LIMITED", "-SYSTEM_PICKER_STUB"])
        let library = app.buttons["image.library.open"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        let system = app.buttons["image.library.system"]
        XCTAssertTrue(system.waitForExistence(timeout: 5))
        system.tap()
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8), "the pick lands in the editor")
        XCTAssertEqual(photos.count, 1)
        expectEditor(on: imageIDs().first, step: "1/1", "on the system pick")
        skip.tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5))
    }

    /// The Cutout step shows the subject lifted on this phone before
    /// anything is applied (the `-CUTOUT_PREVIEW stub` stand-in for Vision);
    /// the page is untouched until Edit, which cuts out as before.
    func testTheCutoutStepPreviewsTheSubject() {
        launch(["-SAMPLE_SHAPES", "-CUTOUT_PREVIEW", "stub"])
        add([0])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8))
        XCTAssertFalse(preview.exists, "the preview belongs to the Cutout step")

        app.buttons["photo.tile.cutout"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5), "the subject is previewed")
        XCTAssertEqual(app.buttons["photo.composer.action"].label, "Edit")
        var state = canvasState()
        XCTAssertEqual(images(state).count, 1, "still a photo: nothing applied")
        XCTAssertEqual(state["undoDepth"] as? Int, 1, "the preview records no step")
        // One send past AI consent: the placed photo's background
        // description, which every Add makes (dev's too). The preview none.
        XCTAssertEqual(state["aiSent"] as? Int, 1, "the preview sent nothing")

        app.buttons["photo.composer.action"].tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 8), "Edit cuts it out and closes the editor")
        state = canvasState()
        let kinds = (state["elements"] as? [[String: Any]] ?? []).compactMap { $0["kind"] as? String }
        XCTAssertEqual(kinds, ["sticker"], "the photo became a sticker in place")
        app.buttons["editor.undo"].tap()
        XCTAssertEqual(photos.count, 1, "one Undo takes the cutout back, as before")
    }

    /// A flat photo has no subject: the Cutout step stays as it was.
    func testNoSubjectShowsNoPreview() {
        launch(["-CUTOUT_PREVIEW", "stub"])
        add([0])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8))
        app.buttons["photo.tile.cutout"].tap()
        XCTAssertEqual(app.buttons["photo.composer.action"].label, "Edit")
        XCTAssertFalse(preview.waitForExistence(timeout: 3), "no subject, no preview")
        XCTAssertFalse(app.staticTexts["photo.notice"].exists, "and nothing said about it")
    }

    /// Long-press on a placed photo opens that one photo as before: no walk
    /// and no Skip editing.
    func testALongPressedPhotoOpensTheSingleEditor() {
        launch()
        add([0, 1])
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        skip.tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5))
        let ids = imageIDs()

        photos.element(boundBy: 1).press(forDuration: 0.9)
        let edit = app.buttons["Edit photo"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        expectEditor(on: ids[1], step: "", "the long-pressed photo, on its own")
        XCTAssertFalse(skip.exists, "no Skip editing on a photo opened by hand")
        XCTAssertFalse(app.staticTexts["Photo 1 of 2"].exists)
        app.buttons["nav.trailing"].tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5), "Done returns to the page")
        XCTAssertFalse(editorUp.exists, "and opens no other photo")
    }
}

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

    /// The sheet docks to the canvas card's foot, which the scene keeps
    /// 6 pt above the tool bar (7.5 pt clear on screen). The tools'
    /// accessibility frames reach 8 pt above the drawn bar (their hit
    /// area), so even dev's sheet "overlaps" them by 2 pt: the check is
    /// against the card's foot (the debug probe's board frame), and that
    /// the sheet ends exactly where it ends without the row.
    private func assertTheSheetClearsTheToolBar(textSize: String, _ arguments: [String]) {
        launch(["-SAMPLE_SHAPES", "-CUTOUT_PREVIEW", "stub"] + arguments)
        add([0])
        XCTAssertTrue(editorUp.waitForExistence(timeout: 8))
        let sheet = any("photo.sheet")
        let stage = any("photo.lifted")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let board = canvasState()["board"] as? [Double] ?? []
        XCTAssertEqual(board.count, 2, "the probe gives the card's top and height")
        let cardFoot = (board.first ?? 0) + (board.last ?? 0)
        let toolBarTop = app.buttons["mode.image"].frame.minY
        let before = sheet.frame, stageBefore = stage.frame
        print("FOLLOWUP1 \(textSize) screen \(app.frame.size) card foot \(cardFoot) tool frame top \(toolBarTop);",
              "no row: sheet \(before) stage \(stageBefore)")
        // Seen through on a phone where dev's own sheet runs past the card
        // (the shot still says how it looks).
        continueAfterFailure = true
        XCTAssertLessThanOrEqual(before.maxY, cardFoot + 0.5, "without the row the sheet ends on the card (dev)")

        app.buttons["photo.tile.cutout"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        let after = sheet.frame
        print("FOLLOWUP1 \(textSize) with the row: sheet \(after) stage \(stage.frame)")
        shot("314-6-cutout-step-\(Int(app.frame.width))x\(Int(app.frame.height))-\(textSize)-text")
        XCTAssertGreaterThan(after.height, before.height, "the preview row grew the sheet")
        XCTAssertLessThanOrEqual(after.maxY, cardFoot + 0.5, "the sheet does not run past the card under the tool bar")
        XCTAssertEqual(after.maxY, before.maxY, accuracy: 1, "it ends where it ends without the row")
        XCTAssertLessThan(stage.frame.height, stageBefore.height, "the photo gave up the room")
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

extension XCUIApplication {
    /// #314: the photos an Add placed open in the photo editor; a test that
    /// only wanted them placed skips it, and they stay as placed.
    func skipPhotoEditing(timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        let skip = buttons["photo.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: timeout), "the picks open in the photo editor",
                      file: file, line: line)
        skip.tap()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 5), "Skip editing closes it", file: file, line: line)
    }
}
