import XCTest

/// #236: with limited photo access, photos picked through the system
/// picker while an Add imports queue behind it: the tool stays open until
/// the last one lands, then the photo editor opens on the Add's first
/// pick and walks every photo that landed, the queued one last (#314).
/// `-SYSTEM_PICKER_STUB` stands in for the out-of-process picker with one
/// canned photo.
final class ImageEditingQueueUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITEST", "-PHOTOS-LIMITED", "-IMPORT_DELAY", "3000", "-SYSTEM_PICKER_STUB"]
        app.launch()
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.image"].waitForExistence(timeout: 5))
        app.buttons["mode.image"].tap()
        let library = app.buttons["image.library.open"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        XCTAssertTrue(any("image.library.photo.0").waitForExistence(timeout: 5))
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

    private func canvasState() -> [String: Any] {
        let probe = app.descendants(matching: .any).matching(identifier: "debug.state")
            .matching(NSPredicate(format: "label CONTAINS '\"scene\":\"canvas\"'")).firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        let data = probe.label.data(using: .utf8) ?? Data()
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func waitForPhotos(_ count: Int, timeout: TimeInterval, _ message: String) {
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == \(count)"), object: photos)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: timeout), .completed, message)
    }

    func testASystemPickWhileAnAddImportsLandsBeforeTheEditorOpens() {
        any("image.library.photo.0").tap()
        app.buttons["image.composer.add"].tap()
        let system = app.buttons["image.library.system"]
        XCTAssertTrue(system.isHittable, "the system picker stays offered while the pick imports")
        system.tap()

        waitForPhotos(1, timeout: 6, "the Add's pick landed")
        XCTAssertTrue(any("image.library.grid").exists, "the tool stays open for the queued pick")
        XCTAssertFalse(app.buttons["photo.filter.bw"].exists, "the editor waits for the queued pick")

        waitForPhotos(2, timeout: 8, "the queued system pick landed too")
        XCTAssertTrue(app.buttons["photo.filter.bw"].waitForExistence(timeout: 5), "then the editor opens")
        XCTAssertFalse(any("image.library.grid").exists, "and the tool is closed")
        var state = canvasState()
        let ids = (state["elements"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(state["photoEditing"] as? String, ids.first, "on the Add's pick, not the queued one")
        XCTAssertEqual(state["photoStep"] as? String, "1/2", "both landed photos are walked")
        XCTAssertEqual(state["undoDepth"] as? Int, 2, "each import is still its own undo step")

        app.buttons["nav.trailing"].tap()
        XCTAssertTrue(app.staticTexts["Photo 2 of 2"].waitForExistence(timeout: 5))
        state = canvasState()
        XCTAssertEqual(state["photoEditing"] as? String, ids.last, "then the queued one")
        app.buttons["nav.trailing"].tap()
        XCTAssertTrue(app.miraComposer.waitForExistence(timeout: 5), "Done on the last one returns to the page")
    }
}
