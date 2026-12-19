import XCTest

/// ios #340 (IOS-6) part 3, design.md 1.6, 1.7, 2.1-2.3 and 5.3, on the
/// in-memory server: "Make together..." and "New page together" make a
/// page together; its owner and editors edit it in the full editor
/// (viewers and own pages have no Edit); the writer is said to be editing
/// while the editor is open; someone else's save shows a banner and is
/// merged on Save, with a toast; a page deleted meanwhile keeps the edit
/// in Daily Log. `-SHARED-STORY`'s writer edits "Sintra", which Ann and
/// Sam made together; `UITestSharedEditing` makes Sam save and Ann delete.
final class SharedTogetherUITests: XCTestCase {
    var app: XCUIApplication!
    /// One 10 s pull while the editor or the reader is open, and a redraw.
    let refresh: TimeInterval = 14

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.appearance = .light
        app = nil
    }

    // MARK: Making a page together

    func testMakeTogetherFromAJournalPageCopiesItInAsAPageMadeTogether() {
        launch(["-SHARED-SEED"])
        openDailyLog()
        app.buttons["note.Lunch by the river"].press(forDuration: 1.2)
        menuItem("Make together...").tap()
        XCTAssertEqual(any("shareTo.title").label, "Make together...")
        let mira = any("shareTo.mira")
        XCTAssertTrue(mira.waitForExistence(timeout: 5))
        XCTAssertEqual(mira.label, "Mira can see this page when any of you asks for help")
        any("shareTo.Lisbon").tap()

        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 10), "Lisbon opens")
        let card = any("shared.page.Lunch by the river")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        expectValue(card, lacks: "Uploading", timeout: 20)
        card.tap()
        XCTAssertEqual(byline(), "Made by you", "a page made together")
        XCTAssertTrue(app.buttons["reading.edit"].exists, "its owner edits it")
        app.buttons["reading.back"].tap()
        any("shared.back").tap()
        // Lisbon opened over Daily Log, where the sheet was.
        if !app.buttons["note.Lunch by the river"].waitForExistence(timeout: 3) { openDailyLog() }
        app.buttons["note.Lunch by the river"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5), "the original stays")
        XCTAssertFalse(any("reading.sharedIn").exists, "no chip, and never Update")
    }

    func testNewPageTogetherFromPlusOpensTheEditorAndSavesAPageMadeTogether() {
        launch(["-SHARED-SEED"])
        openLisbon()
        openPlus()
        XCTAssertTrue(menuItem("New page").exists, "today's own page is still there")
        menuItem("New page together").tap()
        addTextBlock("Tiles on every wall")
        app.buttons["Save"].tap()

        let card = any("shared.page.Tiles on every wall")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "saved in Lisbon")
        expectValue(card, lacks: "Uploading", timeout: 20)
        card.tap()
        XCTAssertEqual(byline(), "Made by you")
        XCTAssertTrue(app.buttons["reading.edit"].exists)
    }

    // MARK: Editing

    func testTwoEditorsInTurnSeeEachOthersSaves() {
        launch(["-SHARED-STORY", "-SHARED-STORY-SAVES", "-SHARED-EDIT-SAM-AFTER"])
        openSintra()
        app.buttons["reading.edit"].tap()
        addTextBlock("Tiles everywhere")
        app.buttons["Save"].tap()

        XCTAssertTrue(app.staticTexts["Tiles everywhere"].waitForExistence(timeout: 10), "the writer's save")
        XCTAssertTrue(app.staticTexts["We got lost twice"].exists)
        XCTAssertTrue(app.staticTexts["Sam went back for more"].waitForExistence(timeout: refresh),
                      "Sam's save on top of it, within one refresh")
        XCTAssertTrue(app.staticTexts["Tiles everywhere"].exists, "the writer's stays")
        XCTAssertFalse(any("shared.toast").exists, "nothing was merged")
    }

    /// ios #344: the same, with "Alfama"'s second photo failing with 503
    /// all along in Lisbon. Only Alfama waits.
    func testASaveIsNotHeldBehindAnotherPagesFailingUpload() {
        launch(["-SHARED-STORY", "-SHARED-EDIT-SAM-AFTER"])
        openSintra()
        app.buttons["reading.edit"].tap()
        addTextBlock("Tiles everywhere")
        app.buttons["Save"].tap()

        XCTAssertTrue(app.staticTexts["Tiles everywhere"].waitForExistence(timeout: 10), "the writer's save")
        XCTAssertTrue(app.staticTexts["Sam went back for more"].waitForExistence(timeout: refresh),
                      "the save reached the server, and Sam saved on top of it")
        app.buttons["reading.back"].tap()
        expectValue(any("shared.page.Sintra"), lacks: "Uploading", timeout: 5)
        let alfama = any("shared.page.Alfama")
        XCTAssertTrue(alfama.waitForExistence(timeout: 5))
        XCTAssertTrue((alfama.value as? String ?? "").contains("Uploading 1 of 2"), "\(alfama.value ?? "")")
    }

    func testAConflictIsMergedAndBothAdditionsAreKeptAndCredited() {
        launch(["-SHARED-STORY", "-SHARED-STORY-SAVES", "-SHARED-EDIT-SAM-SAVES"])
        openSintra()
        app.buttons["reading.edit"].tap()
        let banner = any("shared.editor.banner")
        XCTAssertTrue(banner.waitForExistence(timeout: refresh), "Sam's save shows in the editor")
        XCTAssertEqual(banner.label, "Sam saved changes. They'll be merged when you save.")
        addTextBlock("Tiles everywhere")
        app.buttons["Save"].tap()

        let toast = any("shared.toast")
        XCTAssertTrue(toast.waitForExistence(timeout: 10))
        XCTAssertEqual(toast.label, "Sam also changed this page. Both changes are kept.")
        let mine = app.staticTexts["Tiles everywhere"], sams = app.staticTexts["The sun came out"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10))
        XCTAssertTrue(sams.exists, "Sam's addition")
        XCTAssertTrue(app.staticTexts["Sintra in the fog"].exists)
        // Both were added on the same free spot of each one's own copy: the
        // merged page moves the writer's below what is there (ios #340).
        for _ in 0..<10 where mine.frame.intersects(sams.frame) { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertFalse(mine.frame.intersects(sams.frame), "\(mine.frame) over \(sams.frame)")
        XCTAssertGreaterThan(mine.frame.minY, sams.frame.maxY, "the writer's line goes below Sam's")
        app.buttons["reading.whoAddedWhat"].tap()
        let tags = app.descendants(matching: .any).matching(identifier: "reading.authorTag")
        XCTAssertTrue(tags.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(Set(tags.allElementsBoundByIndex.map(\.label)), ["Ann", "Sam", "You"])
        let made = byline()
        XCTAssertTrue(made.hasPrefix("Made by") && ["Ann", "Sam", "you"].allSatisfy(made.contains), made)
    }

    func testAnEditOfAPageDeletedMeanwhileLandsInDailyLog() {
        launch(["-SHARED-STORY", "-SHARED-STORY-SAVES", "-SHARED-EDIT-OWNER-DELETES"])
        openSintra()
        app.buttons["reading.edit"].tap()
        addTextBlock("Tiles everywhere")
        app.buttons["Save"].tap()

        let toast = any("shared.toast")
        XCTAssertTrue(toast.waitForExistence(timeout: refresh))
        XCTAssertEqual(toast.label, "Sintra is no longer in Lisbon. Your changes are in Daily Log.")
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5), "the reader went with the page")
        XCTAssertFalse(any("shared.page.Sintra").exists, "not made again")
        any("shared.back").tap()
        openDailyLog()
        let kept = app.buttons.matching(NSPredicate(format: "identifier IN %@",
                                                    ["note.Sintra in the fog", "note.Tiles everywhere"])).firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout: 5), "filed in Daily Log")
        kept.tap()
        XCTAssertTrue(app.staticTexts["Tiles everywhere"].waitForExistence(timeout: 5), "with the writer's edit")
        XCTAssertTrue(app.staticTexts["We got lost twice"].exists)
    }

    func testTheWriterIsEditingWhileTheEditorIsOpen() {
        launch(["-SHARED-STORY"])
        openSintra()
        let probe = any("debug.sharedPresence")
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        expectLabel(probe, "idle")
        app.buttons["reading.edit"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        expectLabel(any("debug.sharedPresence"), "editing")
        app.buttons["nav.leading"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        expectLabel(any("debug.sharedPresence"), "idle")
        XCTAssertFalse(any("shared.toast").exists, "left unchanged: no draft")
        XCTAssertFalse(any("reading.draft").exists)
    }

    func testAViewerHasNoEditAndAnOwnPageNeither() {
        launch(["-SHARED-STORY", "-SHARED-STORY-VIEWER"])
        openSintra()
        XCTAssertFalse(app.buttons["reading.edit"].exists, "a viewer never edits")
        app.terminate()
        launch(["-SHARED-STORY"])
        openLisbon()
        any("shared.page.Tram 28").tap()
        XCTAssertTrue(any("reading.byline").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reading.edit"].exists, "Ann's own page: today's reader")
    }

    func testLeavingCountsWhatTheWriterAddedToPagesMadeTogether() {
        launch(["-SHARED-STORY"])
        openSintra()
        app.buttons["reading.edit"].tap()
        addTextBlock("Tiles everywhere")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Tiles everywhere"].waitForExistence(timeout: 10))
        app.buttons["reading.back"].tap()
        leaveMenu()
        let alert = app.alerts["Leave Lisbon?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let message = """
            Your 1 page will be removed from Lisbon. What you added to 1 page made together will be removed too. \
            Your own collections are not touched.
            """
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label == %@", message)).firstMatch.exists,
                      "\(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        alert.buttons["Cancel"].tap()
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    func testShots() {
        for (forest, dark) in [(false, false), (false, true), (true, false), (true, true)] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            launch(["-SHARED-STORY", "-SHARED-STORY-SAVES", "-SHARED-EDIT-SAM-SAVES"])
            let suffix = (forest ? "forest" : "system") + (dark ? "-dark" : "-light")
            if forest { chooseForest() }

            openDailyLog()
            app.buttons["note.Lunch by the river"].press(forDuration: 1.2)
            menuItem("Make together...").tap()
            XCTAssertTrue(any("shareTo.mira").waitForExistence(timeout: 5))
            shot("make-together-\(suffix)")
            app.swipeDown(velocity: .fast)
            XCTAssertTrue(any("shareTo.title").waitForNonExistence(timeout: 5))
            app.buttons["Home"].firstMatch.tap()

            openLisbon()
            openPlus()
            shot("plus-choice-\(suffix)")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            XCTAssertTrue(app.buttons["New page together"].waitForNonExistence(timeout: 5))

            any("shared.page.Sintra").tap()
            app.buttons["reading.edit"].tap()
            XCTAssertTrue(any("shared.editor.banner").waitForExistence(timeout: refresh))
            shot("editor-banner-\(suffix)")
            addTextBlock("Tiles everywhere")
            app.buttons["Save"].tap()
            XCTAssertTrue(any("shared.toast").waitForExistence(timeout: 10))
            shot("merge-toast-\(suffix)", wait: 0.4)

            app.buttons["reading.back"].tap()
            leaveMenu()
            XCTAssertTrue(app.alerts["Leave Lisbon?"].waitForExistence(timeout: 5))
            shot("leave-together-\(suffix)")
            app.alerts.buttons["Cancel"].tap()
            app.terminate()
        }
    }
}
