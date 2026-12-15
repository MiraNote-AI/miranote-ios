import XCTest

/// ios #322 (IOS-8) on the in-memory server: report a page from the reader,
/// a member from the members list and a collection from its share link;
/// block a member (their pages go, and in the writer's own collection they
/// leave it) and the owner of a collection the writer is in; unblock in
/// Settings; the safety address in Settings > About; a suspended writer's
/// refusals. Without sharing (`-NO-ACCOUNTS`) Settings is as before.
final class SharedReportBlockUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Report

    func testReportAPageFromTheReader() {
        launch(["-SHARED-CREW", "editor"])
        openLisbon()
        any("shared.page.Ferry").tap()
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reading.report"].exists, "not on the writer's own page")
        app.buttons["reading.back"].tap()

        any("shared.page.Tram 28").tap()
        let report = app.buttons["reading.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertEqual(report.label, "Report")
        report.tap()
        XCTAssertEqual(text("shared.report.title"), "Report this page")
        let send = app.buttons["shared.report.send"]
        XCTAssertFalse(send.isEnabled, "a reason first")
        for reason in ["spam", "sexual", "harassment", "violence", "other"] {
            XCTAssertTrue(any("shared.report.reason.\(reason)").exists, reason)
        }
        any("shared.report.reason.harassment").tap()
        writeNote("Mean words in the caption.")
        XCTAssertEqual(text("shared.report.count"), "26/500")
        send.tap()
        expectThanks()
        XCTAssertEqual(app.buttons["shared.report.block"].label, "Block Ann", "about a person: Block is offered")
        app.buttons["shared.report.done"].tap()
        XCTAssertTrue(any("shared.report.thanks").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reading.report"].exists, "back in the reader")
    }

    func testTooManyReportsSaysSoAndTriesAgain() {
        launch(["-SHARED-CREW", "editor", "-SHARED-REPORT-RATE"])
        openLisbon()
        any("shared.page.Pasteis").tap()
        app.buttons["reading.report"].tap()
        any("shared.report.reason.spam").tap()
        app.buttons["shared.report.send"].tap()
        let problem = any("shared.report.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(problem.label, "Too many tries. Try again in a little while.")
        let again = app.buttons["shared.report.send"]
        XCTAssertEqual(again.label, "Try again")
        again.tap()
        expectThanks()
        XCTAssertEqual(app.buttons["shared.report.block"].label, "Block Sam")
    }

    func testReportAMemberAsAViewer() {
        launch(["-SHARED-CREW", "viewer"])
        openLisbon()
        openMembers()
        XCTAssertFalse(any("shared.member.Mia.menu").exists, "not on the writer's own row")
        openMenu("Sam")
        XCTAssertFalse(app.buttons["shared.member.role"].exists, "a viewer has no owner's actions")
        XCTAssertTrue(app.buttons["shared.member.block"].exists)
        app.buttons["shared.member.report"].tap()
        XCTAssertEqual(text("shared.report.title"), "Report Sam")
        any("shared.report.reason.spam").tap()
        app.buttons["shared.report.send"].tap()
        expectThanks()
        XCTAssertEqual(app.buttons["shared.report.block"].label, "Block Sam")
    }

    /// Signed out, Report asks for the sign-in first, as Join does; the
    /// report names the link alone (api #188), and offers no Block.
    func testReportFromTheJoinSheet() {
        launch(["-SHARED-LINKS", "-SIGN-IN-ASK", "-OPEN-URL", "miranote://s/" + token("porto_editor")])
        let report = app.buttons["shared.join.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 8), "on the invite")
        report.tap()
        let apple = app.buttons["signIn.apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 5), "the sign-in sheet first")
        apple.tap()
        XCTAssertTrue(any("shared.report.title").waitForExistence(timeout: 8))
        XCTAssertEqual(text("shared.report.title"), "Report this collection")
        any("shared.report.reason.sexual").tap()
        app.buttons["shared.report.send"].tap()
        expectThanks()
        XCTAssertFalse(app.buttons["shared.report.block"].exists, "a link names nobody to block")
        app.buttons["shared.report.done"].tap()
        XCTAssertTrue(app.buttons["shared.join.join"].waitForExistence(timeout: 5), "the invite, signed in now")
    }

    // MARK: Block

    func testBlockAMemberOfTheWritersOwnCollectionAndTheirPagesGo() {
        launch(["-SHARED-CREW", "owner"])
        openLisbon()
        XCTAssertTrue(any("shared.page.Tram 28").waitForExistence(timeout: 8))
        openMembers()
        openMenu("Ann")
        XCTAssertTrue(app.buttons["shared.member.role"].exists, "the owner's actions stay")
        app.buttons["shared.member.block"].tap()
        confirmBlock("Ann", saying: "You won't see their pages, and they can't join collections you own. "
                     + "They'll also be removed from Lisbon.")
        XCTAssertTrue(any("shared.member.Ann").waitForNonExistence(timeout: 8), "off the members list")
        XCTAssertTrue(any("shared.member.Sam").exists)
        any("shared.members.sheet").swipeDown(velocity: .fast)
        for page in ["Tram 28", "Belem", "Alfama"] {
            XCTAssertTrue(any("shared.page.\(page)").waitForNonExistence(timeout: 5), page)
        }
        XCTAssertTrue(any("shared.page.Ferry").exists, "the writer's own stays")
    }

    func testBlockTheOwnerOfACollectionTheWriterIsIn() {
        launch(["-SHARED-CREW", "editor"])
        openLisbon()
        XCTAssertTrue(any("shared.page.Tram 28").waitForExistence(timeout: 8))
        openMembers()
        openMenu("Ann")
        app.buttons["shared.member.block"].tap()
        confirmBlock("Ann", saying: "You won't see their pages, and they can't join collections you own.")
        let ann = any("shared.member.Ann")
        expectLabel(ann, containing: "Blocked")
        XCTAssertTrue(ann.label.contains("Owner"), "she stays the owner: \(ann.label)")
        openMenu("Ann")
        XCTAssertTrue(app.buttons["shared.member.report"].exists)
        XCTAssertFalse(app.buttons["shared.member.block"].exists, "blocked already")
        any("shared.members.sheet").tap()
        any("shared.members.sheet").swipeDown(velocity: .fast)
        XCTAssertTrue(any("shared.page.Tram 28").waitForNonExistence(timeout: 5), "her page is hidden")
        XCTAssertTrue(any("shared.page.Pasteis").exists)
    }

    func testBlockTheAuthorFromTheReportSheet() {
        launch(["-SHARED-CREW", "editor"])
        openLisbon()
        any("shared.page.Pasteis").tap()
        app.buttons["reading.report"].tap()
        any("shared.report.reason.spam").tap()
        app.buttons["shared.report.send"].tap()
        expectThanks()
        app.buttons["shared.report.block"].tap()
        confirmBlock("Sam", saying: "You won't see their pages, and they can't join collections you own.")
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 8), "the page went, and the reader")
        XCTAssertTrue(any("shared.page.Pasteis").waitForNonExistence(timeout: 5))
        XCTAssertTrue(any("shared.page.Tram 28").exists)
    }

    func testUnblockInSettingsShowsThePagesAgain() {
        launch(["-SHARED-CREW", "editor", "-SHARED-BLOCKED-SAM"])
        openLisbon()
        XCTAssertTrue(any("shared.page.Tram 28").waitForExistence(timeout: 8))
        XCTAssertFalse(any("shared.page.Pasteis").exists, "Sam's page is hidden")
        any("shared.back").tap()
        openBlockedPeople()
        let sam = any("settings.blocked.Sam")
        XCTAssertTrue(sam.waitForExistence(timeout: 8))
        XCTAssertEqual(sam.label, "Sam Park")
        app.buttons["settings.blocked.Sam.unblock"].tap()
        XCTAssertTrue(any("settings.blocked.empty").waitForExistence(timeout: 8))
        XCTAssertEqual(text("settings.blocked.empty"), "You haven't blocked anyone.")
        app.buttons["settings.back"].tap()
        app.buttons["settings.back"].tap()
        openLisbon()
        XCTAssertTrue(any("shared.page.Pasteis").waitForExistence(timeout: 8), "shown again")
    }

    // MARK: Settings

    func testTheSafetyAddressIsInSettingsAbout() {
        launch(["-SHARED-SEED"])
        app.buttons["home.settings"].tap()
        let safety = any("settings.safety")
        for _ in 0..<4 where !safety.isHittable { app.swipeUp() }
        XCTAssertTrue(safety.waitForExistence(timeout: 5))
        XCTAssertEqual(safety.label, "safety@miranote.app")
        XCTAssertTrue(app.staticTexts["ABOUT"].exists)
        XCTAssertTrue(app.staticTexts["Safety contact"].exists)
        XCTAssertTrue(app.buttons["settings.blocked"].exists, "and Blocked people, signed in")
    }

    func testABuildWithoutSharingShowsNeitherBlockedPeopleNorTheAddress() {
        launch(["-NO-ACCOUNTS"])
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.buttons["settings.language"].waitForExistence(timeout: 5))
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(any("settings.blocked").exists)
        XCTAssertFalse(any("settings.safety").exists)
        XCTAssertFalse(app.staticTexts["SHARING"].exists)
        XCTAssertFalse(app.staticTexts["ABOUT"].exists)
        XCTAssertFalse(app.staticTexts["safety@miranote.app"].exists)
    }

    // MARK: Suspended

    func testASuspendedWritersRefusedCardSaysSoWithoutTryAgain() {
        launch(["-SHARED-SEED", "-SHARED-SUSPENDED"])
        shareLunchToLisbon()
        expectLabel(any("shared.page.Lunch by the river"), containing: "Couldn't upload")
        any("shared.page.failure").tap()
        let alert = app.alerts["Your sharing is suspended."]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(alert.buttons["Try again"].exists, "trying again cannot work")
        XCTAssertTrue(alert.buttons["Remove"].exists)
        alert.buttons["OK"].tap()
    }

    func testASuspendedWritersRenameIsRefusedOnHomeAndTheInviteSaysWhy() {
        launch(["-SHARED-SEED", "-SHARED-SUSPENDED"])
        openLisbon()
        openMenuItem("shared.menu.invite", "Invite")
        let problem = any("shared.invite.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 8))
        XCTAssertEqual(problem.label, "Your sharing is suspended.")
        XCTAssertFalse(app.buttons["shared.invite.retry"].exists)
        dragDown(any("shared.invite.title"))
        XCTAssertTrue(problem.waitForNonExistence(timeout: 5))

        openMenuItem("shared.menu.rename", "Rename")
        let rename = app.alerts["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.textFields.firstMatch.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "Porto")
        rename.buttons["Save"].firstMatch.tap()
        let refused = app.alerts["Couldn't rename to Porto"]
        if !refused.waitForExistence(timeout: 5) {
            any("shared.back").tap()
            XCTAssertTrue(refused.waitForExistence(timeout: 8), "Home says why")
        }
        XCTAssertTrue(refused.staticTexts["Your sharing is suspended."].exists)
        refused.buttons["OK"].tap()
    }

    func testASuspendedWritersNameIsRefused() {
        launch(["-SHARED-SUSPENDED"])
        let tile = app.buttons["collection.new"]
        reveal(tile)
        tile.tap()
        menuItem("collection.new.shared", "New shared collection").tap()
        let name = app.textFields["shared.name.field"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Mia")
        app.buttons["shared.name.continue"].tap()
        let problem = any("shared.create.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 8))
        XCTAssertEqual(problem.label, "Your sharing is suspended.")
    }
}
