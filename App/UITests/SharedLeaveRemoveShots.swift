import XCTest

/// ios #321's screenshots for design review, in System (light) and Forest
/// (dark): written to SHOTS_DIR when set, and attached to the run.
extension SharedLeaveRemoveUITests {
    func testShots() {
        for forest in [false, true] {
            let suffix = forest ? "forest" : "system"
            start(["-SHARED-CREW", "editor"], forest: forest)
            openLisbon()
            menu("shared.menu.leave", "Leave")
            answer("Leave Lisbon?", saying: nil, with: nil)
            shot("leave-confirm-\(suffix)")
            app.terminate()

            start(["-SHARED-CREW", "owner"], forest: forest)
            ownerShots(suffix)
            app.terminate()

            start(["-SHARED-CREW", "owner", "-SHARED-CREW-LONG-NAMES"], forest: forest)
            openLisbon()
            openMembers()
            XCTAssertTrue(any("shared.member.Annabelle.menu").waitForExistence(timeout: 5))
            shot("member-actions-long-name-\(suffix)")
            app.terminate()

            start(["-SHARED-CREW", "owner", "-SHARED-CREW-NO-EDITOR"], forest: forest)
            openLisbon()
            menu("shared.menu.leave", "Leave")
            XCTAssertTrue(any("shared.leave.noEditor").waitForExistence(timeout: 5))
            shot("owner-leave-no-editor-\(suffix)")
            app.terminate()

            start(["-SHARED-NOTICES"], forest: forest)
            XCTAssertTrue(any("shared.notice").waitForExistence(timeout: 10))
            shot("notices-\(suffix)")
            app.terminate()

            start(["-SHARED-SEED", "-SHARED-UPLOAD-REFUSED"], forest: forest)
            refusedAndAccountShots(suffix)
            app.terminate()
        }
    }

    private func start(_ arguments: [String], forest: Bool) {
        launch(arguments)
        if forest { chooseForest() }
    }

    /// The owner's confirms, leave sheet and member actions.
    private func ownerShots(_ suffix: String) {
        openLisbon()
        deleteCard("Tram 28")
        answer("Delete for everyone?", saying: nil, with: nil)
        shot("delete-page-\(suffix)")
        app.alerts.buttons["Cancel"].tap()
        menu("shared.menu.delete", "Delete for everyone")
        answer("Delete Lisbon for everyone?", saying: nil, with: nil)
        shot("delete-collection-\(suffix)")
        app.alerts.buttons["Cancel"].tap()
        menu("shared.menu.leave", "Leave")
        any("shared.leave.chooseOwner").tap()
        XCTAssertTrue(any("shared.leave.owner.Ann").waitForExistence(timeout: 3))
        shot("owner-leave-\(suffix)")
        any("shared.leave.cancel").tap()
        openMembers()
        any("shared.member.Ann.menu").tap()
        XCTAssertTrue(app.buttons["Make owner"].firstMatch.waitForExistence(timeout: 3))
        shot("member-actions-\(suffix)")
    }

    /// A refused card's actions, then the Delete account sheet.
    private func refusedAndAccountShots(_ suffix: String) {
        shareLunchToLisbon()
        expectValue(any("shared.page.Lunch by the river"), contains: "Couldn't upload")
        any("shared.page.failure").tap()
        answer("Shared storage is full", saying: nil, with: nil)
        shot("refused-actions-\(suffix)")
        app.alerts.buttons["OK"].tap()
        any("shared.back").tap()
        app.buttons["Home"].firstMatch.tap()
        app.buttons["home.settings"].tap()
        app.buttons["settings.deleteAccount"].tap()
        XCTAssertTrue(app.staticTexts["What is deleted from shared collections"].waitForExistence(timeout: 5))
        shot("delete-account-\(suffix)")
    }
}
