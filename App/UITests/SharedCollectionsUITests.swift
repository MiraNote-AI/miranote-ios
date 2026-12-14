import XCTest

/// ios #319 (IOS-4): shared collections on Home, their screen, and the
/// reader, on the in-memory server (`-SHARED-STORY`, `UITestSharedStory`):
/// Ann's "Lisbon" with Sam and the writer, three authors, a page made
/// together, the writer's page still uploading, and "Porto", which Ann
/// deleted. Without the engine (`-NO-ACCOUNTS`) Home is as before.
final class SharedCollectionsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-UITEST", "-SHARED-STORY"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    private func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private var lisbon: XCUIElement { any("shared.collection.Lisbon") }

    private func page(_ title: String) -> XCUIElement { any("shared.page.\(title)") }

    /// Scrolls Home until `element` can be tapped: its grid is lazy, so a
    /// card below the fold is not there until scrolled to.
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<6 {
            if element.waitForExistence(timeout: 2), element.isHittable { return }
            app.swipeUp()
        }
        XCTFail("\(element) is not on screen", file: file, line: line)
    }

    private func openLisbon() {
        reveal(lisbon)
        lisbon.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
        XCTAssertTrue(page("Tram 28").waitForExistence(timeout: 5))
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    private func expectValue(_ element: XCUIElement, contains words: String, file: StaticString = #filePath,
                             line: UInt = #line) {
        let predicate = NSPredicate(format: "value CONTAINS %@", words)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
                                        timeout: 8), .completed,
                       "\(element.identifier): \(value(element))", file: file, line: line)
    }

    // MARK: Home

    func testHomeShowsTheSharedCollectionAfterTheJournalsWithItsNewDot() {
        launch()
        reveal(lisbon)
        expectValue(lisbon, contains: "Shared, new pages")
        let journal = app.buttons["collection.Little Joys"]
        XCTAssertTrue(journal.exists)
        XCTAssertGreaterThanOrEqual(lisbon.frame.minY, journal.frame.minY, "after the journal's collections")
        XCTAssertFalse(any("shared.collection.Porto").exists, "a deleted collection leaves Home")
    }

    func testARemovalNoticeShowsOnce() {
        launch()
        let notice = any("shared.notice")
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertEqual(notice.label, "Ann deleted Porto")
        any("shared.notice.close").tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5))
        openLisbon()
        app.buttons.matching(NSPredicate(format: "label == 'Home'")).firstMatch.tap()
        reveal(lisbon)
        XCTAssertFalse(any("shared.notice").exists, "shown once")
    }

    func testNoSharedCollectionsWithoutTheEngine() {
        launch(["-NO-ACCOUNTS"])
        XCTAssertTrue(app.buttons["collection.Daily Log"].exists)
        reveal(app.buttons["collection.new"])
        let shared = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'shared.'"))
        XCTAssertEqual(shared.count, 0, "no shared card, no notice")
        XCTAssertEqual(any("debug.sharedCollections").label, "-1", "no engine in a build without sign-in")
    }

    // MARK: The collection

    func testTheCollectionSaysWhoAddedEachPageAndHowItsUploadStands() {
        launch()
        openLisbon()
        expectValue(page("Tram 28"), contains: "Ann")
        expectValue(page("Pasteis"), contains: "Sam")
        expectValue(page("Sintra"), contains: "Ann + Sam")
        expectValue(page("Alfama"), contains: "You, Uploading 1 of 2")
        XCTAssertTrue(value(page("Pasteis")).contains("New"), "not opened here yet")

        let members = any("shared.members")
        XCTAssertEqual(value(members), "3")
        members.tap()
        XCTAssertTrue(any("shared.members.sheet").waitForExistence(timeout: 5))
        let ann = any("shared.member.Ann")
        XCTAssertTrue(ann.label.contains("Ann Lee"), ann.label)
        XCTAssertTrue(ann.label.contains("Owner"), ann.label)
        XCTAssertTrue(ann.label.contains("2 pages"), ann.label)
        XCTAssertTrue(ann.label.contains("Joined Dec 9"), ann.label)
        XCTAssertTrue(any("shared.member.Sam").label.contains("1 page"))
        XCTAssertTrue(any("shared.member.You").label.contains("Editor"))
    }

    func testPullToRefreshBringsSamsNewPage() {
        launch()
        openLisbon()
        XCTAssertFalse(page("Late swim").exists, "on the server, not pulled yet")
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(page("Late swim").waitForExistence(timeout: 8), "well before the 15 s pull")
        expectValue(page("Late swim"), contains: "Sam")
    }

    func testOfflineTheCollectionShowsWhatIsOnThisPhone() {
        launch(["-SHARED-OFFLINE"])
        openLisbon()
        XCTAssertTrue(any("shared.offline").exists)
        XCTAssertEqual(any("shared.offline").label, "Showing what's on this phone")
        expectValue(page("Alfama"), contains: "Will upload when you're online")
    }

    // MARK: The reader

    func testTheReaderSaysWhoAddedThePageAndPlaysItsVoiceClip() {
        launch()
        openLisbon()
        page("Pasteis").tap()
        let byline = any("reading.byline")
        XCTAssertTrue(byline.waitForExistence(timeout: 5))
        XCTAssertEqual(byline.label, "Added by Sam, Dec 10")
        XCTAssertFalse(app.buttons["reading.edit"].exists, "shared pages are not edited here")
        XCTAssertFalse(app.buttons["reading.whoAddedWhat"].exists, "one author: nothing to tell apart")

        let play = app.buttons["reading.sound.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        let still = play.label
        // The clip comes down when the page opens; then it plays.
        let playing = NSPredicate(format: "label != %@", still)
        for _ in 0..<5 where play.label == still {
            play.tap()
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: playing, object: play)], timeout: 1.5)
        }
        XCTAssertNotEqual(play.label, still, "the voice clip plays")

        app.buttons["reading.back"].tap()
        XCTAssertTrue(page("Pasteis").waitForExistence(timeout: 5))
        XCTAssertFalse(value(page("Pasteis")).contains("New"), "seen now")
    }

    func testWhoAddedWhatTagsEachElementOfAPageMadeTogether() {
        launch()
        openLisbon()
        page("Sintra").tap()
        let byline = any("reading.byline")
        XCTAssertTrue(byline.waitForExistence(timeout: 5))
        XCTAssertEqual(byline.label, "Made by Ann and Sam")
        let tags = app.descendants(matching: .any).matching(identifier: "reading.authorTag")
        XCTAssertEqual(tags.count, 0)
        app.buttons["reading.whoAddedWhat"].tap()
        XCTAssertTrue(tags.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(tags.allElementsBoundByIndex.map(\.label).sorted(), ["Ann", "Sam"])
        XCTAssertTrue(app.buttons["reading.whoAddedWhat"].isSelected)
        app.buttons["reading.whoAddedWhat"].tap()
        XCTAssertTrue(tags.firstMatch.waitForNonExistence(timeout: 5))
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    func testShots() {
        for forest in [false, true] {
            launch()
            let suffix = forest ? "forest" : "system"
            if forest {
                app.buttons["home.settings"].tap()
                app.buttons["settings.appearance"].tap()
                app.buttons["appearance.forest"].tap()
                app.buttons["settings.back"].tap()
                app.buttons["settings.back"].tap()
                XCTAssertEqual(any("home.root").value as? String, "forest")
            }
            XCTAssertTrue(any("shared.notice").waitForExistence(timeout: 10))
            reveal(lisbon)
            expectValue(lisbon, contains: "new pages")
            shot("home-\(suffix)")
            lisbon.tap()
            XCTAssertTrue(page("Alfama").waitForExistence(timeout: 5))
            shot("collection-\(suffix)")
            page("Sintra").tap()
            app.buttons["reading.whoAddedWhat"].tap()
            shot("reader-together-\(suffix)")
            app.buttons["reading.back"].tap()
            page("Tram 28").tap()
            XCTAssertTrue(any("reading.byline").waitForExistence(timeout: 5))
            shot("reader-\(suffix)")
            app.terminate()
        }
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
