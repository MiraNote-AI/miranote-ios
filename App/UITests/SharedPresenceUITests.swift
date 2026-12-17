import XCTest

/// ios #340 (IOS-6) part 2, design.md 1.6, 2.3 and 5.3: "Sam is adding to
/// this page" on the card and in the reader of a page made together, and
/// the reader's 10 s refresh, on `-SHARED-STORY`'s in-memory server with
/// `UITestSharedPresence`: Sam has "Sintra" (made with Ann) and his own
/// "Pasteis" open in his editor.
final class SharedPresenceUITests: XCTestCase {
    private var app: XCUIApplication!
    /// One 10 s refresh, with room for the pull and a redraw.
    private let refresh: TimeInterval = 14

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.appearance = .light
        app = nil
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-UITEST", "-SHARED-STORY", "-SHARED-PRESENCE"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    private func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func page(_ title: String) -> XCUIElement { any("shared.page.\(title)") }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    private func openLisbon(file: StaticString = #filePath, line: UInt = #line) {
        let lisbon = any("shared.collection.Lisbon")
        for _ in 0..<6 {
            if lisbon.waitForExistence(timeout: 2), lisbon.isHittable { break }
            app.swipeUp()
        }
        lisbon.tap()
        XCTAssertTrue(page("Sintra").waitForExistence(timeout: 5), file: file, line: line)
    }

    private func expectValue(_ element: XCUIElement, contains words: String, timeout: TimeInterval = 8,
                             file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "value CONTAINS %@", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
                                        timeout: timeout), .completed,
                       "\(element.identifier): \(value(element))", file: file, line: line)
    }

    // MARK: Who is adding

    func testSamAddingToSintraShowsOnItsCardAndInTheReader() {
        launch()
        openLisbon()
        expectValue(page("Sintra"), contains: "Ann + Sam, Sam is adding to this page")
        page("Sintra").tap()
        let adding = any("reading.adding")
        XCTAssertTrue(adding.waitForExistence(timeout: 5))
        XCTAssertEqual(adding.label, "Sam is adding to this page")
        XCTAssertEqual(any("reading.byline").label, "Made by Ann and Sam", "under the Made by line")
        XCTAssertLessThan(any("reading.byline").frame.maxY, adding.frame.maxY)
    }

    func testTwoPeopleAddingAreNamedTogether() {
        launch(["-SHARED-PRESENCE-ANN"])
        openLisbon()
        expectValue(page("Sintra"), contains: "Ann and Sam are adding to this page")
        page("Sintra").tap()
        let adding = any("reading.adding")
        XCTAssertTrue(adding.waitForExistence(timeout: 5))
        XCTAssertEqual(adding.label, "Ann and Sam are adding to this page")
    }

    func testAnOwnPageNeverSaysSomeoneIsAdding() {
        launch()
        openLisbon()
        expectValue(page("Sintra"), contains: "Sam is adding to this page")
        XCTAssertFalse(value(page("Pasteis")).contains("adding"), "Sam edits his own page: it does not say so")
        XCTAssertFalse(value(page("Alfama")).contains("adding"))
        page("Pasteis").tap()
        XCTAssertTrue(any("reading.byline").waitForExistence(timeout: 5))
        XCTAssertEqual(any("reading.byline").label, "Added by Sam, Dec 10")
        XCTAssertFalse(any("reading.adding").exists)
    }

    // MARK: The reader's refresh

    func testWhenSamStopsTheLineGoesWithinOneRefresh() {
        launch(["-SHARED-PRESENCE-STOPS"])
        openLisbon()
        page("Sintra").tap()
        let adding = any("reading.adding")
        XCTAssertTrue(adding.waitForExistence(timeout: 5), "as the reader opens, Sam is still adding")
        // Sam closed his editor as the reader opened: the next pull says so.
        XCTAssertTrue(adding.waitForNonExistence(timeout: refresh), "gone within one refresh")
        XCTAssertTrue(app.buttons["reading.back"].exists, "still in the reader")
        XCTAssertEqual(any("reading.byline").label, "Made by Ann and Sam")

        app.buttons["reading.back"].tap()
        XCTAssertTrue(page("Sintra").waitForExistence(timeout: 5))
        XCTAssertFalse(value(page("Sintra")).contains("adding"), "nor on its card")
    }

    func testSamsSaveShowsInTheOpenReaderWithItsPhoto() {
        launch(["-SHARED-PRESENCE-SAVES"])
        openLisbon()
        page("Sintra").tap()
        XCTAssertTrue(any("reading.byline").waitForExistence(timeout: 5))
        let sun = app.staticTexts["The sun came out"]
        XCTAssertTrue(app.staticTexts["We got lost twice"].exists)
        XCTAssertFalse(sun.exists, "saved on Sam's phone as the reader opened: not pulled yet")
        XCTAssertFalse(any("reading.photo").exists)

        XCTAssertTrue(sun.waitForExistence(timeout: refresh), "in place, within one refresh")
        XCTAssertTrue(any("reading.photo").waitForExistence(timeout: 5), "its photo fetched and drawn")
        XCTAssertTrue(app.staticTexts["We got lost twice"].exists, "what was there stays")
        XCTAssertTrue(app.buttons["reading.back"].exists, "without leaving the reader")
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    /// The card and the reader in System and Forest, with the phone in
    /// light and in dark mode (each theme sets its own scheme).
    func testShots() {
        for dark in [false, true] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            for forest in [false, true] {
                let suffix = (forest ? "forest" : "system") + (dark ? "-dark" : "-light")
                for (two, arguments) in [(false, [String]()), (true, ["-SHARED-PRESENCE-ANN"])] {
                    launch(arguments)
                    if forest { chooseForest() }
                    openLisbon()
                    expectValue(page("Sintra"), contains: "adding to this page")
                    shot("card\(two ? "-two" : "")-\(suffix)")
                    page("Sintra").tap()
                    XCTAssertTrue(any("reading.adding").waitForExistence(timeout: 5))
                    shot("reader\(two ? "-two" : "")-\(suffix)")
                    app.terminate()
                }
            }
        }
    }

    private func chooseForest() {
        app.buttons["home.settings"].tap()
        app.buttons["settings.appearance"].tap()
        app.buttons["appearance.forest"].tap()
        app.buttons["settings.back"].tap()
        app.buttons["settings.back"].tap()
        XCTAssertEqual(any("home.root").value as? String, "forest")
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
}
