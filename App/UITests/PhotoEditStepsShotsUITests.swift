import XCTest

/// #314 review screenshots, attached to the run and, with SHOTS_DIR set
/// (TEST_RUNNER_SHOTS_DIR for xcodebuild), written there: Recents with one
/// and three picks, what Add opens on (photo 1 of 3 with Skip editing), the
/// page after Skip editing, a long-pressed photo's editor, its Cutout step
/// with the preview, and the walk in Chinese. It runs on a build without
/// the walk too, for the before shots: each is what that build shows then.
final class PhotoEditStepsShotsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private var photos: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "element.image")
    }

    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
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

    private func openRecents(_ arguments: [String]) {
        app.launchArguments = ["-UITEST", "-SAMPLE_SHAPES", "-CUTOUT_PREVIEW", "stub"] + arguments
        app.launch()
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.image"].waitForExistence(timeout: 5))
        app.buttons["mode.image"].tap()
        let library = app.buttons["image.library.open"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        XCTAssertTrue(any("image.library.photo.0").waitForExistence(timeout: 5))
    }

    /// Adds the three picked photos.
    private func addThree() {
        app.buttons["image.composer.add"].tap()
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 3"), object: photos)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 8), .completed)
        // The walk opens on photo 1, where there is one.
        _ = app.buttons["photo.skip"].waitForExistence(timeout: 3)
    }

    func testShots() {
        openRecents([])
        any("image.library.photo.0").tap()
        shot("314-1-recents-1-picked")
        any("image.library.photo.1").tap()
        any("image.library.photo.2").tap()
        shot("314-2-recents-3-picked")
        addThree()
        shot("314-3-after-add-step-1-of-3")

        let skip = app.buttons["photo.skip"]
        if skip.exists { skip.tap() }
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5))
        shot("314-4-page-after-skip")

        photos.element(boundBy: 0).press(forDuration: 0.9)
        let edit = app.buttons["Edit photo"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(app.buttons["photo.tile.cutout"].waitForExistence(timeout: 5))
        shot("314-5-long-press-editor")

        app.buttons["photo.tile.cutout"].tap()
        _ = any("photo.cutout.preview").waitForExistence(timeout: 5)
        shot("314-6-cutout-step")
    }

    func testShotsInChinese() {
        openRecents(["-AppleLanguages", "(zh-Hans)"])
        for pick in 0...2 { any("image.library.photo.\(pick)").tap() }
        addThree()
        shot("314-7-zh-after-add-step-1-of-3")
    }
}
