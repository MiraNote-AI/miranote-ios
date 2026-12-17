import XCTest

/// The steps `SharedTogetherUITests` take (ios #340).
extension SharedTogetherUITests {
    func launch(_ arguments: [String]) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func menuItem(_ label: String) -> XCUIElement {
        let item = app.buttons[label].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), label)
        return item
    }

    /// Scrolls Home down, then up, until `element` can be tapped.
    func reveal(_ element: XCUIElement) {
        for step in 0..<12 {
            if element.waitForExistence(timeout: 2), element.isHittable { return }
            if step < 6 { app.swipeUp() } else { app.swipeDown() }
        }
        XCTFail("\(element) is not on screen")
    }

    func openDailyLog() {
        let journal = app.buttons["collection.Daily Log"]
        reveal(journal)
        journal.tap()
        XCTAssertTrue(app.buttons["note.Lunch by the river"].waitForExistence(timeout: 5))
    }

    func openLisbon() {
        let lisbon = any("shared.collection.Lisbon")
        reveal(lisbon)
        lisbon.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
    }

    func openSintra() {
        openLisbon()
        let sintra = any("shared.page.Sintra")
        XCTAssertTrue(sintra.waitForExistence(timeout: 5))
        sintra.tap()
        XCTAssertTrue(any("reading.byline").waitForExistence(timeout: 5))
    }

    /// "+": its menu, tapped again if the first tap came mid-redraw.
    func openPlus() {
        let plus = app.buttons["shared.add"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            plus.tap()
            if app.buttons["New page together"].waitForExistence(timeout: 3) { return }
        }
        XCTFail("the + menu did not open")
    }

    func leaveMenu() {
        let menu = any("shared.menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let leave = app.buttons["shared.menu.leave"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 3))
        leave.tap()
    }

    func byline() -> String {
        let byline = any("reading.byline")
        XCTAssertTrue(byline.waitForExistence(timeout: 5))
        return byline.label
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
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
    }

    func chooseForest() {
        app.buttons["home.settings"].tap()
        app.buttons["settings.appearance"].tap()
        app.buttons["appearance.forest"].tap()
        app.buttons["settings.back"].tap()
        app.buttons["settings.back"].tap()
        XCTAssertEqual(any("home.root").value as? String, "forest")
    }

    func expectValue(_ element: XCUIElement, lacks words: String, timeout: TimeInterval) {
        let predicate = NSPredicate(format: "NOT (value CONTAINS %@)", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
                                        timeout: timeout), .completed, "\(element.value ?? "")")
    }

    func expectLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 8) {
        let predicate = NSPredicate(format: "label == %@", label)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
                                        timeout: timeout), .completed, "\(element.identifier): \(element.label)")
    }

    func shot(_ name: String, wait: TimeInterval = 1.2) {
        Thread.sleep(forTimeInterval: wait)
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
