import XCTest

/// The steps `SharedAddPageUITests` take (ios #320).
extension SharedAddPageUITests {
    func launch(_ arguments: [String]) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Scrolls Home until `element` can be tapped (its grid is lazy).
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<6 {
            if element.waitForExistence(timeout: 2), element.isHittable { return }
            app.swipeUp()
        }
        XCTFail("\(element) is not on screen", file: file, line: line)
    }

    func menuItem(_ label: String) -> XCUIElement {
        let item = app.buttons[label].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), label)
        return item
    }

    func openDailyLog() {
        let journal = app.buttons["collection.Daily Log"]
        reveal(journal)
        journal.tap()
        XCTAssertTrue(app.buttons["note.\(page)"].waitForExistence(timeout: 5))
    }

    func openLisbon() {
        let lisbon = any("shared.collection.Lisbon")
        reveal(lisbon)
        lisbon.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
    }

    /// From a journal or Lisbon back to Home.
    func backToHome() {
        let home = app.buttons["Home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
    }

    /// The long-press menu's "Share to...", then a collection; Lisbon opens.
    func shareFromGrid(to collection: String) {
        app.buttons["note.\(page)"].press(forDuration: 1.2)
        menuItem("Share to...").tap()
        let row = any("shareTo.\(collection)")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 10), "the collection opens")
    }

    func copyCard() -> XCUIElement {
        let card = any("shared.page.\(page)")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        return card
    }

    func deleteFromGrid() {
        let cover = app.buttons["note.\(page)"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        cover.press(forDuration: 1.2)
        menuItem("Delete").tap()
    }

    /// From Home: Restore in the bin, then back to Home.
    func restoreFromBin() {
        let bin = app.buttons["home.trash"]
        reveal(bin)
        bin.tap()
        let restore = app.buttons["trash.restore.\(page)"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        backToHome()
    }

    func addTextBlock(_ text: String) {
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text)
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    /// The stub library's first photo, through the Image tool.
    func addPhoto() {
        app.buttons["mode.image"].tap()
        let library = app.buttons["image.library.open"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        let photo = any("image.library.photo.0")
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.tap()
        app.buttons["image.composer.add"].tap()
        app.skipPhotoEditing()
        XCTAssertTrue(any("element.image").waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
    }

    func expectValue(_ element: XCUIElement, contains words: String, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) {
        let shows = NSPredicate(format: "value CONTAINS %@", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shows, object: element)],
                                        timeout: timeout), .completed,
                       "\(element.value ?? "") lacks \(words)", file: file, line: line)
    }

    func expectValue(_ element: XCUIElement, lacks words: String, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) {
        let gone = NSPredicate(format: "NOT (value CONTAINS %@)", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: gone, object: element)],
                                        timeout: timeout), .completed,
                       "\(element.value ?? "") still has \(words)", file: file, line: line)
    }

    func chooseForest() {
        app.buttons["home.settings"].tap()
        app.buttons["settings.appearance"].tap()
        app.buttons["appearance.forest"].tap()
        app.buttons["settings.back"].tap()
        app.buttons["settings.back"].tap()
    }

    func shot(_ name: String) {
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
