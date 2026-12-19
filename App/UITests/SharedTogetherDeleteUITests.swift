import XCTest

/// ios #345 (design.md 1.7, api route 15), on `-SHARED-STORY`'s in-memory
/// server: the writer, an editor, makes a page together, Ann and Sam add
/// to it (`-SHARED-EDIT-OTHERS-ADD`), and the writer, its creator, deletes
/// it for everyone; the confirm says what Ann and Sam added goes too.
/// Another editor has no Delete on "Sintra", which Ann started.
extension SharedTogetherUITests {
    func testItsCreatorDeletesAPageMadeTogetherAndTheConfirmNamesTheOthers() {
        launch(["-SHARED-STORY", "-SHARED-STORY-SAVES", "-SHARED-EDIT-OTHERS-ADD"])
        openLisbon()
        makeTilesTogetherAndWaitForTheOthers()
        app.buttons["reading.back"].tap()

        let card = any("shared.page.Tiles on every wall")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.press(forDuration: 1.2)
        let item = app.buttons["Delete for everyone"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "its card offers it to its creator")
        item.tap()
        expectTilesConfirm().buttons["Cancel"].tap()

        card.tap()
        let delete = app.buttons["reading.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the reader offers it to its creator")
        delete.tap()
        expectTilesConfirm().buttons["Delete"].tap()

        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5), "the reader went with the page")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "gone from Lisbon")
        // The collection screen pulls every 15 s: the server no longer has it.
        Thread.sleep(forTimeInterval: 17)
        XCTAssertFalse(card.exists, "a pull does not bring it back")
        XCTAssertTrue(any("shared.page.Sintra").exists, "the other pages stay")
    }

    func testAnotherEditorHasNoDeleteOnAPageMadeTogetherTheyDidNotStart() {
        launch(["-SHARED-STORY", "-SHARED-STORY-SAVES"])
        openSintra()
        XCTAssertTrue(app.buttons["reading.edit"].exists, "an editor edits it")
        XCTAssertFalse(app.buttons["reading.delete"].exists, "Ann started it: no Delete")
        app.buttons["reading.back"].tap()
        let card = any("shared.page.Sintra")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.press(forDuration: 1.2)
        XCTAssertFalse(app.buttons["Delete for everyone"].waitForExistence(timeout: 3), "nor on its card")
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    func testDeleteTogetherShots() {
        for (forest, dark) in [(false, false), (false, true), (true, false), (true, true)] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            launch(["-SHARED-STORY", "-SHARED-STORY-SAVES", "-SHARED-EDIT-OTHERS-ADD"])
            if forest { chooseForest() }
            openLisbon()
            makeTilesTogetherAndWaitForTheOthers()
            let delete = app.buttons["reading.delete"]
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            delete.tap()
            let alert = expectTilesConfirm()
            shot("delete-together-" + (forest ? "forest" : "system") + (dark ? "-dark" : "-light"))
            alert.buttons["Cancel"].tap()
            app.terminate()
        }
    }

    /// "+", New page together, "Tiles on every wall", Save; once it is up,
    /// its reader, until Ann's and Sam's lines show.
    func makeTilesTogetherAndWaitForTheOthers() {
        openPlus()
        menuItem("New page together").tap()
        addTextBlock("Tiles on every wall")
        app.buttons["Save"].tap()
        let card = any("shared.page.Tiles on every wall")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "saved in Lisbon")
        expectValue(card, lacks: "Uploading", timeout: 20)
        card.tap()
        XCTAssertTrue(app.staticTexts["Ann found the tram"].waitForExistence(timeout: 2 * refresh), "Ann's line")
        XCTAssertTrue(app.staticTexts["Sam swam at dusk"].waitForExistence(timeout: refresh), "Sam's line")
    }

    /// The confirm of the writer's "Tiles on every wall": its title, and
    /// what Ann and Sam added.
    func expectTilesConfirm() -> XCUIElement {
        let alert = app.alerts["Delete Tiles on every wall for everyone?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.alerts.firstMatch.label)
        let message = NSPredicate(format: "label == %@", "What Ann and Sam added to it goes too.")
        XCTAssertTrue(alert.staticTexts.matching(message).firstMatch.exists,
                      "\(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        return alert
    }
}
