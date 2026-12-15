import XCTest

/// The steps `SharedReportBlockUITests` take (ios #322).
extension SharedReportBlockUITests {
    func launch(_ arguments: [String]) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        if !arguments.contains("-OPEN-URL") {
            XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        }
    }

    func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// An element's words, once it is there.
    func text(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let element = any(identifier)
        XCTAssertTrue(element.waitForExistence(timeout: 8), identifier, file: file, line: line)
        return element.label
    }

    /// As the app's `UITestSharedLinks.token`: the name padded to 43.
    func token(_ name: String) -> String {
        name + String(repeating: "_", count: 43 - name.count)
    }

    /// Scrolls until `element` can be tapped (Home's grid is lazy).
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<6 {
            if element.waitForExistence(timeout: 2), element.isHittable { return }
            app.swipeUp()
        }
        XCTFail("\(element) is not on screen", file: file, line: line)
    }

    /// A menu item by its identifier, or by its words.
    func menuItem(_ identifier: String, _ label: String) -> XCUIElement {
        let byID = app.buttons[identifier].firstMatch
        return byID.waitForExistence(timeout: 3) ? byID : app.buttons[label].firstMatch
    }

    func openLisbon() {
        let lisbon = any("shared.collection.Lisbon")
        reveal(lisbon)
        lisbon.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
    }

    /// The collection's menu, then one of its items.
    func openMenuItem(_ identifier: String, _ label: String) {
        let menu = any("shared.menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        menuItem(identifier, label).tap()
    }

    func openMembers() {
        any("shared.members").tap()
        XCTAssertTrue(any("shared.members.sheet").waitForExistence(timeout: 5))
    }

    /// A member row's "..." menu.
    func openMenu(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let menu = any("shared.member.\(name).menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "\(name) has a menu", file: file, line: line)
        menu.tap()
        XCTAssertTrue(app.buttons["shared.member.report"].waitForExistence(timeout: 3), "Report for everyone",
                      file: file, line: line)
    }

    /// "Block <name>?", its message, then Block.
    func confirmBlock(_ name: String, saying message: String, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts["Block \(name)?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "no confirm", file: file, line: line)
        let words = alert.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(words.contains(message), "\(words)", file: file, line: line)
        alert.buttons["Block"].firstMatch.tap()
    }

    /// Drags a sheet down by `element` until it goes.
    func dragDown(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
    }

    /// The note field, typed into.
    func writeNote(_ note: String) {
        let field = any("shared.report.note")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(note)
    }

    func expectThanks(file: StaticString = #filePath, line: UInt = #line) {
        let thanks = any("shared.report.thanks")
        XCTAssertTrue(thanks.waitForExistence(timeout: 8), "sent", file: file, line: line)
        XCTAssertEqual(thanks.label, "Thanks. We'll look at this within 24 hours.", file: file, line: line)
    }

    func expectLabel(_ element: XCUIElement, _ words: String, file: StaticString = #filePath, line: UInt = #line) {
        let shows = NSPredicate(format: "label == %@", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shows, object: element)],
                                        timeout: 8), .completed, "\(element.label) is not \(words)",
                       file: file, line: line)
    }

    func expectLabel(_ element: XCUIElement, containing words: String, file: StaticString = #filePath,
                     line: UInt = #line) {
        let shows = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)
        let waited = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shows, object: element)],
                                      timeout: 10)
        XCTAssertEqual(waited, .completed, "\(element.label) \(element.value ?? "") lacks \(words)",
                       file: file, line: line)
    }

    /// Settings > Blocked people.
    func openBlockedPeople() {
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 8))
        app.buttons["home.settings"].tap()
        let row = app.buttons["settings.blocked"]
        for _ in 0..<3 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.staticTexts["Blocked people"].waitForExistence(timeout: 5))
    }

    /// Daily Log's "Lunch by the river", shared to Lisbon from its grid.
    func shareLunchToLisbon() {
        let journal = app.buttons["collection.Daily Log"]
        reveal(journal)
        journal.tap()
        let note = app.buttons["note.Lunch by the river"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.press(forDuration: 1.2)
        app.buttons["Share to..."].firstMatch.tap()
        let row = any("shareTo.Lisbon")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 10))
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
