import XCTest

/// ios #320 (IOS-5) on the in-memory server: "Share to..." copies a saved
/// journal page into a shared collection, where it shows at once
/// "Uploading" and then as done, or says why the server refused it; the
/// original's reader says "Shared in Lisbon" and, once edited and saved,
/// "Update?"; deleting the original asks about the copy (Keep it there is
/// the default), and restoring it from the bin shares nothing again; a
/// page over the limits is not copied. "+" in the collection saves a new
/// page there, or in Daily Log if the collection went meanwhile. Without
/// the engine nothing changes.
final class SharedAddPageUITests: XCTestCase {
    var app: XCUIApplication!
    let page = "Lunch by the river"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Adding and uploading

    func testAnAddedPageShowsUploadingThenDone() {
        launch(["-SHARED-SEED", "-SHARED-UPLOAD-SLOW"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")

        let card = copyCard()
        expectValue(card, contains: "Uploading")
        XCTAssertEqual(any("shared.collection.screen").exists, true, "the collection opens at once")
        expectValue(card, lacks: "Uploading", timeout: 30)
        XCTAssertEqual(card.value as? String, "You")
    }

    func testARefusedUploadSaysWhy() {
        launch(["-SHARED-SEED", "-SHARED-UPLOAD-REFUSED"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")

        let card = copyCard()
        expectValue(card, contains: "Couldn't upload")
        any("shared.page.failure").tap()
        XCTAssertTrue(app.alerts["Shared storage is full"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].firstMatch.tap()
    }

    func testAPageOverTheLimitsSaysSoAndIsNotCopied() {
        launch(["-SHARED-SEED", "-SHARED-MAX-ELEMENTS", "2"])
        openDailyLog()
        app.buttons["note.\(page)"].press(forDuration: 1.2)
        menuItem("Share to...").tap()
        let problem = any("shareTo.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(problem.label, "This page is too big to share.")
        XCTAssertFalse(any("shareTo.Lisbon").exists, "nothing to pick")
        XCTAssertFalse(any("shareTo.new").exists)
    }

    // MARK: The original

    func testTheOriginalSaysSharedInAndUpdateSendsItsEdit() {
        launch(["-SHARED-SEED"])
        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(any("reading.sharedIn").exists, "not shared yet")

        app.buttons["reading.shareTo"].tap()
        any("shareTo.Lisbon").tap()
        XCTAssertTrue(copyCard().exists)
        any("shared.back").tap()

        let sharedIn = any("reading.sharedIn")
        XCTAssertTrue(sharedIn.waitForExistence(timeout: 5))
        XCTAssertEqual(sharedIn.label, "Shared in Lisbon")
        XCTAssertFalse(app.buttons["reading.update"].exists, "nothing changed since the copy")

        app.buttons["reading.edit"].tap()
        addTextBlock("and a second coffee")
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let update = app.buttons["reading.update"]
        XCTAssertTrue(update.waitForExistence(timeout: 10), "saved after the copy")
        XCTAssertEqual(update.label, "Update?")

        update.tap()
        let alert = app.alerts["Update the copy in Lisbon?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Update"].firstMatch.tap()
        XCTAssertTrue(update.waitForNonExistence(timeout: 10))
        XCTAssertEqual(sharedIn.label, "Shared in Lisbon")

        // The copy in Lisbon has the edit; it still says when it was added.
        app.buttons["reading.back"].tap()
        backToHome()
        openLisbon()
        copyCard().tap()
        XCTAssertTrue(app.staticTexts["and a second coffee"].waitForExistence(timeout: 5))
        XCTAssertTrue(any("reading.byline").label.hasPrefix("Added by you, "), any("reading.byline").label)
    }

    func testDeletingTheOriginalKeepsTheCopyByDefaultAndRestoringSharesNothing() {
        launch(["-SHARED-SEED"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")
        XCTAssertTrue(copyCard().exists)
        any("shared.back").tap()

        deleteFromGrid()
        let question = app.alerts["This page is also in Lisbon. Remove it there too?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons["Keep it there"].firstMatch.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))

        backToHome()
        openLisbon()
        XCTAssertTrue(copyCard().exists, "kept there")
        any("shared.back").tap()
        restoreFromBin()

        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertEqual(any("reading.sharedIn").label, "Shared in Lisbon", "the copy it kept")
        app.buttons["reading.back"].tap()
        backToHome()
        openLisbon()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "shared.page.\(page)").count, 1,
                       "restoring copied nothing again")
    }

    func testRemoveThereTooDeletesTheCopyAndRestoringSharesNothing() {
        launch(["-SHARED-SEED"])
        openDailyLog()
        shareFromGrid(to: "Lisbon")
        XCTAssertTrue(copyCard().exists)
        any("shared.back").tap()

        deleteFromGrid()
        let question = app.alerts["This page is also in Lisbon. Remove it there too?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons["Remove there too"].firstMatch.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))

        backToHome()
        openLisbon()
        XCTAssertTrue(app.staticTexts["No pages here yet."].waitForExistence(timeout: 5))
        any("shared.back").tap()
        restoreFromBin()

        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(any("reading.sharedIn").exists, "no copy left, none made")
        app.buttons["reading.back"].tap()
        backToHome()
        openLisbon()
        XCTAssertTrue(app.staticTexts["No pages here yet."].waitForExistence(timeout: 5))
    }

    // MARK: "+" in a shared collection

    func testPlusInASharedCollectionSavesANewPageThereNotInTheJournal() {
        launch(["-SHARED-SEED"])
        openLisbon()
        app.buttons["shared.add"].tap()
        menuItem("New page").tap()
        addTextBlock("Tiles on every wall")
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()

        let card = any("shared.page.Tiles on every wall")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "saved in Lisbon")
        expectValue(card, lacks: "Uploading", timeout: 20)
        XCTAssertEqual(card.value as? String, "You")
        any("shared.back").tap()
        openDailyLog()
        XCTAssertFalse(app.buttons["note.Tiles on every wall"].exists, "the journal keeps nothing of it")
    }

    func testSaveAfterTheCollectionWentKeepsThePageInDailyLog() {
        launch(["-SHARED-SEED", "-SHARED-GONE-IN-BACKGROUND"])
        openLisbon()
        app.buttons["shared.add"].tap()
        menuItem("New page").tap()
        addTextBlock("Tiles on every wall")
        addPhoto()

        // Lisbon is deleted from another phone while the editor is up; the
        // pull on coming back takes it off this one.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        save.tap()

        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 10), "Lisbon is gone: Home")
        XCTAssertFalse(any("shared.collection.Lisbon").exists)
        openDailyLog()
        let kept = app.buttons["note.Tiles on every wall"]
        XCTAssertTrue(kept.waitForExistence(timeout: 5), "filed in Daily Log, not lost")
        kept.tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertTrue(any("reading.photo").waitForExistence(timeout: 5), "with its photo drawn, not a placeholder")
    }

    func testAViewerHasNoPlus() {
        launch(["-SHARED-SEED", "-SHARED-SEED-ROLE", "viewer"])
        openLisbon()
        XCTAssertFalse(app.buttons["shared.add"].exists)
    }

    // MARK: Beta builds

    func testWithoutTheEngineDeletingAsksNothingAndTheReaderIsAsBefore() {
        launch(["-NO-ACCOUNTS"])
        openDailyLog()
        app.buttons["note.\(page)"].tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(any("reading.sharedIn").exists)
        XCTAssertFalse(app.buttons["reading.shareTo"].exists)
        app.buttons["reading.back"].tap()

        deleteFromGrid()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "no question without sharing")
        XCTAssertFalse(app.buttons["note.\(page)"].exists, "in the bin, as before")
    }

    // MARK: Screenshots (design review)

    func testShots() {
        for forest in [false, true] {
            let suffix = forest ? "forest" : "system"
            launch(["-SHARED-SEED", "-SHARED-UPLOAD-SLOW"])
            if forest { chooseForest() }
            openDailyLog()
            shareFromGrid(to: "Lisbon")
            expectValue(copyCard(), contains: "Uploading")
            shot("uploading-\(suffix)")
            any("shared.back").tap()
            app.buttons["note.\(page)"].tap()
            app.buttons["reading.edit"].tap()
            addTextBlock("and a second coffee")
            app.buttons["Save"].tap()
            XCTAssertTrue(app.buttons["reading.update"].waitForExistence(timeout: 10))
            shot("shared-in-update-\(suffix)")
            app.buttons["reading.back"].tap()
            deleteFromGrid()
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
            shot("delete-question-\(suffix)")
            app.terminate()

            launch(["-SHARED-SEED", "-SHARED-UPLOAD-REFUSED"])
            if forest { chooseForest() }
            openDailyLog()
            shareFromGrid(to: "Lisbon")
            expectValue(copyCard(), contains: "Couldn't upload")
            shot("failed-\(suffix)")
            app.terminate()

            launch(["-SHARED-SEED", "-SHARED-MAX-ELEMENTS", "2"])
            if forest { chooseForest() }
            openDailyLog()
            app.buttons["note.\(page)"].press(forDuration: 1.2)
            menuItem("Share to...").tap()
            XCTAssertTrue(any("shareTo.problem").waitForExistence(timeout: 5))
            shot("too-big-\(suffix)")
            app.terminate()
        }
    }
}
