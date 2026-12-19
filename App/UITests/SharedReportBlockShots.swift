import XCTest

/// ios #322's screenshots for design review, in System (light) and Forest
/// (dark): written to SHOTS_DIR when set, and attached to the run.
extension SharedReportBlockUITests {
    func testShots() {
        for forest in [false, true] {
            let suffix = forest ? "forest" : "system"
            start(["-SHARED-CREW", "editor"], forest: forest)
            readerShots(suffix)
            app.terminate()

            start(["-SHARED-CREW", "viewer"], forest: forest)
            openLisbon()
            openMembers()
            openMenu("Sam")
            shot("member-menu-viewer-\(suffix)")
            app.buttons["shared.member.block"].tap()
            XCTAssertTrue(app.alerts["Block Sam?"].waitForExistence(timeout: 5))
            shot("block-confirm-\(suffix)")
            app.alerts.buttons["Cancel"].tap()
            app.terminate()

            start(["-SHARED-CREW", "owner"], forest: forest)
            openLisbon()
            openMembers()
            openMenu("Ann")
            app.buttons["shared.member.block"].tap()
            XCTAssertTrue(app.alerts["Block Ann?"].waitForExistence(timeout: 5))
            shot("block-confirm-owned-\(suffix)")
            app.alerts.buttons["Cancel"].tap()
            app.terminate()

            // The join sheet opens at launch, before a theme can be picked;
            // it is a light system sheet in every theme.
            if !forest {
                start(["-SHARED-LINKS", "-OPEN-URL", "miranote://s/" + token("porto_editor")], forest: false)
                XCTAssertTrue(app.buttons["shared.join.report"].waitForExistence(timeout: 8))
                shot("join-report-\(suffix)")
                app.terminate()
            }

            start(["-SHARED-CREW", "editor", "-SHARED-BLOCKED-SAM"], forest: forest)
            settingsShots(suffix)
            app.terminate()

            start(["-SHARED-SEED", "-SHARED-SUSPENDED"], forest: forest)
            shareLunchToLisbon()
            expectLabel(any("shared.page.Lunch by the river"), containing: "Couldn't upload")
            shot("suspended-card-\(suffix)")
            any("shared.page.failure").tap()
            XCTAssertTrue(app.alerts["Your sharing is suspended."].waitForExistence(timeout: 5))
            shot("suspended-detail-\(suffix)")
            app.terminate()
        }
    }

    private func start(_ arguments: [String], forest: Bool) {
        launch(arguments)
        if forest { chooseForest() }
    }

    /// Report in the reader, the sheet with a reason and a note, then the
    /// thanks with Block.
    private func readerShots(_ suffix: String) {
        openLisbon()
        any("shared.page.Tram 28").tap()
        XCTAssertTrue(app.buttons["reading.report"].waitForExistence(timeout: 5))
        shot("reader-report-\(suffix)")
        app.buttons["reading.report"].tap()
        any("shared.report.reason.harassment").tap()
        shot("report-sheet-\(suffix)")
        writeNote("Mean words in the caption.")
        any("shared.report.title").tap()
        shot("report-sheet-note-\(suffix)")
        app.buttons["shared.report.send"].tap()
        expectThanks()
        shot("report-thanks-\(suffix)")
    }

    /// Settings scrolled to About, then the Blocked people list. Once About
    /// is on screen, Blocked people sits under the sticky Settings header and
    /// a tap on it misses (ios #342), so the list opens again from Home, the
    /// way the list tests open it.
    private func settingsShots(_ suffix: String) {
        app.buttons["home.settings"].tap()
        let safety = any("settings.safety")
        for _ in 0..<4 where !safety.isHittable { app.swipeUp() }
        shot("settings-about-\(suffix)")
        app.buttons["settings.back"].tap()
        openBlockedPeople()
        XCTAssertTrue(any("settings.blocked.Sam").waitForExistence(timeout: 8))
        shot("blocked-people-\(suffix)")
    }
}
