import XCTest

/// The steps `SharedLeaveRemoveUITests` take (ios #321).
extension SharedLeaveRemoveUITests {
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

    func openLisbon() {
        let lisbon = any("shared.collection.Lisbon")
        reveal(lisbon)
        lisbon.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
    }

    /// The collection's menu, then one of its items by identifier or words.
    func menu(_ identifier: String, _ label: String) {
        let menu = any("shared.menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let byID = app.buttons[identifier].firstMatch
        let item = byID.waitForExistence(timeout: 3) ? byID : app.buttons[label].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), label)
        item.tap()
    }

    /// Waits for the alert titled `title`, checks its message, and taps `button`.
    func answer(_ title: String, saying message: String?, with button: String?,
                file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts[title]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "no alert \(title)", file: file, line: line)
        if let message {
            XCTAssertTrue(alert.staticTexts[message].exists,
                          "\(alert.staticTexts.allElementsBoundByIndex.map(\.label))", file: file, line: line)
        }
        if let button { alert.buttons[button].tap() }
    }

    /// Back on Home with no Lisbon card.
    func expectLisbonGone(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8), "back on Home",
                      file: file, line: line)
        XCTAssertTrue(any("shared.collection.Lisbon").waitForNonExistence(timeout: 5), file: file, line: line)
        app.expectSharedCollections(0, file: file, line: line)
    }

    func openMembers() {
        any("shared.members").tap()
        XCTAssertTrue(any("shared.members.sheet").waitForExistence(timeout: 5))
    }

    /// The owner's menu on a member's row, then one of its items.
    func memberAction(_ name: String, _ identifier: String, _ label: String) {
        let menu = any("shared.member.\(name).menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "\(name) has the owner's menu")
        menu.tap()
        let byID = app.buttons[identifier].firstMatch
        (byID.waitForExistence(timeout: 3) ? byID : app.buttons[label].firstMatch).tap()
    }

    func expectValue(_ element: XCUIElement, contains words: String, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) {
        let shows = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shows, object: element)],
                                        timeout: timeout), .completed,
                       "\(element.label) \(element.value ?? "") lacks \(words)", file: file, line: line)
    }

    /// Long-press a card, then "Delete for everyone".
    func deleteCard(_ title: String) {
        let card = any("shared.page.\(title)")
        XCTAssertTrue(card.waitForExistence(timeout: 8), title)
        card.press(forDuration: 1.2)
        let item = app.buttons["Delete for everyone"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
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
