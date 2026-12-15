import XCTest

/// ios #317 (IOS-2) on the in-memory server: "New shared collection" from
/// Home's tile (the sign-in sheet when signed out, "How should others see
/// you?" on the first share, then the collection on Home at once); the
/// Invite sheet for the owner, an editor and a viewer (Q5); reset with a
/// confirm; rename; the Invite sheet offline; "Share to..." from the grid
/// and the reader. Without the engine (`-NO-ACCOUNTS`, today's beta
/// builds) the tile, the menus and the reader are as before.
final class SharedInviteUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Create

    func testTheFirstShareAsksTheNameThenTheCollectionShowsOnHome() {
        launch()
        setProfileName("Ada Park")
        newSharedCollection()
        let name = app.textFields["shared.name.field"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), "the name sheet first")
        XCTAssertEqual(name.value as? String, "Ada Park", "prefilled from the profile")
        let rules = any("shared.rules")
        XCTAssertTrue(rules.exists)
        XCTAssertEqual(rules.label, "By sharing you agree to the community rules.")
        app.buttons["shared.name.continue"].tap()

        let title = app.textFields["shared.create.field"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["shared.create.done"].isEnabled, "a name first")
        title.tap()
        title.typeText("Porto trip")
        app.buttons["shared.create.done"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))

        let card = any("shared.collection.Porto trip")
        reveal(card)
        XCTAssertEqual(card.value as? String, "Shared")
        XCTAssertEqual(any("debug.sharedCollections").label, "1")

        // Asked once: the next one goes straight to its name.
        newSharedCollection()
        XCTAssertTrue(app.textFields["shared.create.field"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["shared.name.field"].exists)
        app.buttons["shared.create.cancel"].tap()
    }

    func testSignedOutTheSignInSheetComesFirst() {
        launch(["-SIGN-IN-ASK"])
        newSharedCollection()
        let apple = app.buttons["signIn.apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 5), "the sign-in sheet first")
        apple.tap()
        XCTAssertTrue(app.textFields["shared.name.field"].waitForExistence(timeout: 8), "then the name sheet")
    }

    // MARK: Invite

    func testTheOwnerSharesCopiesAndResetsTheLinks() {
        launch(["-SHARED-SEED"])
        openLisbon()
        openInvite()
        waitForLinks()
        XCTAssertTrue(any("shared.invite.editor").staticTexts["Can add pages"].exists)
        XCTAssertTrue(any("shared.invite.viewer").staticTexts["Can view"].exists)
        XCTAssertNotEqual(link("editor").label, link("viewer").label)
        XCTAssertTrue(app.buttons["shared.invite.editor.share"].exists)
        XCTAssertTrue(app.buttons["shared.invite.viewer.share"].exists)
        let expiry = any("shared.invite.expiry")
        XCTAssertTrue(expiry.label.hasPrefix("Anyone with this link can see the pages in this collection until "),
                      expiry.label)

        let copy = app.buttons["shared.invite.viewer.copy"]
        XCTAssertEqual(copy.label, "Copy")
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")

        let before = link("editor").label
        app.buttons["shared.invite.reset"].tap()
        let confirm = menuItem("shared.invite.reset.confirm", "Reset links")
        XCTAssertTrue(app.staticTexts["Reset both links?"].exists)
        confirm.tap()
        let changed = NSPredicate(format: "label != %@ AND label CONTAINS 'share.miranote.test/s/'", before)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: changed, object: link("editor"))],
                                        timeout: 8), .completed, "a new editor link")
    }

    func testAnEditorSharesTheLinksButCannotResetOrRename() {
        launch(["-SHARED-SEED", "-SHARED-SEED-ROLE", "editor"])
        openLisbon()
        any("shared.menu").tap()
        XCTAssertTrue(menuItem("shared.menu.invite", "Invite").exists)
        XCTAssertFalse(app.buttons["shared.menu.rename"].exists)
        XCTAssertFalse(app.buttons["Rename"].exists)
        menuItem("shared.menu.invite", "Invite").tap()
        waitForLinks()
        XCTAssertTrue(app.buttons["shared.invite.editor.copy"].exists)
        XCTAssertFalse(app.buttons["shared.invite.reset"].exists, "only the owner resets (Q5)")
    }

    func testAViewerHasNoInvite() {
        launch(["-SHARED-SEED", "-SHARED-SEED-ROLE", "viewer"])
        openLisbon()
        XCTAssertTrue(any("shared.members").exists)
        // Since ios #321 a viewer's menu holds Leave alone.
        any("shared.menu").tap()
        XCTAssertTrue(menuItem("shared.menu.leave", "Leave").waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["shared.menu.invite"].exists, "no Invite")
        XCTAssertFalse(app.buttons["shared.menu.rename"].exists, "no Rename")
    }

    func testOfflineTheInviteSheetSaysSoInsteadOfSpinning() {
        launch(["-SHARED-SEED", "-SHARED-OFFLINE"])
        openLisbon()
        openInvite()
        let problem = any("shared.invite.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 3))
        XCTAssertEqual(problem.label, "You're offline. Invite links need a connection.")
        XCTAssertEqual(app.activityIndicators.count, 0, "no spinner")
        XCTAssertTrue(app.buttons["shared.invite.retry"].exists)
    }

    // MARK: Rename

    func testTheOwnerRenamesFromTheMenu() {
        launch(["-SHARED-SEED"])
        openLisbon()
        any("shared.menu").tap()
        menuItem("shared.menu.rename", "Rename").tap()
        let alert = app.alerts["Rename"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "Lisbon, May")
        alert.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Lisbon, May"].waitForExistence(timeout: 5), "the header")
        app.buttons.matching(NSPredicate(format: "label == 'Home'")).firstMatch.tap()
        reveal(any("shared.collection.Lisbon, May"))
        XCTAssertFalse(any("shared.collection.Lisbon").exists)
    }

    // MARK: Share to...

    func testShareToFromTheGridAndTheReader() {
        launch(["-SHARED-SEED"])
        reveal(any("shared.collection.Lisbon"))
        app.swipeDown()
        app.buttons["collection.Daily Log"].tap()
        let cover = app.buttons["note.Lunch by the river"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))

        cover.press(forDuration: 1.2)
        let shareTo = app.buttons["Share to..."]
        XCTAssertTrue(shareTo.waitForExistence(timeout: 5), "in the long-press menu")
        shareTo.tap()
        XCTAssertTrue(any("shareTo.new").waitForExistence(timeout: 5))
        any("shareTo.Lisbon").tap()
        XCTAssertTrue(any("shareTo.title").waitForNonExistence(timeout: 5))
        // Copied in (ios #320): Lisbon opens with the page.
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 10))
        XCTAssertTrue(any("shared.page.Lunch by the river").waitForExistence(timeout: 5))
        any("shared.back").tap()

        // From the reader, into a new shared collection.
        cover.tap()
        let circle = app.buttons["reading.shareTo"]
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        circle.tap()
        any("shareTo.new").tap()
        let name = app.textFields["shared.name.field"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Ada")
        app.buttons["shared.name.continue"].tap()
        let title = app.textFields["shared.create.field"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Porto")
        app.buttons["shared.create.done"].tap()
        XCTAssertTrue(any("shareTo.title").waitForNonExistence(timeout: 8))
        XCTAssertTrue(any("shared.page.Lunch by the river").waitForExistence(timeout: 10), "copied into Porto")
        XCTAssertEqual(app.staticTexts["Porto"].exists, true)
        XCTAssertEqual(any("debug.sharedCollections").label, "2")
    }

    // MARK: Beta builds

    func testWithoutTheEngineTheTileAndTheMenusAreAsBefore() {
        launch(["-NO-ACCOUNTS"])
        let tile = app.buttons["collection.new"]
        reveal(tile)
        tile.tap()
        let alert = app.alerts["New collection"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the tile names a journal collection at once")
        XCTAssertFalse(app.buttons["New shared collection"].exists)
        alert.buttons["Cancel"].tap()

        app.swipeDown()
        app.swipeDown()
        app.buttons["collection.Daily Log"].tap()
        let cover = app.buttons["note.Lunch by the river"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        cover.tap()
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reading.shareTo"].exists, "no Share to... in the reader")
        app.buttons["reading.back"].tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        cover.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Change date"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Share to..."].exists, "no Share to... in the long-press menu")
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    func testShots() {
        for forest in [false, true] {
            let suffix = forest ? "forest" : "system"
            launch(["-SHARED-SEED"])
            if forest {
                app.buttons["home.settings"].tap()
                app.buttons["settings.appearance"].tap()
                app.buttons["appearance.forest"].tap()
                app.buttons["settings.back"].tap()
                app.buttons["settings.back"].tap()
            }
            setProfileName("Ada Park")
            newSharedCollection()
            XCTAssertTrue(app.textFields["shared.name.field"].waitForExistence(timeout: 5))
            shot("name-sheet-\(suffix)")
            app.buttons["shared.create.cancel"].tap()
            openLisbon()
            openInvite()
            waitForLinks()
            shot("invite-owner-\(suffix)")
            app.buttons["shared.invite.reset"].tap()
            XCTAssertTrue(app.staticTexts["Reset both links?"].waitForExistence(timeout: 5))
            shot("reset-confirm-\(suffix)")
            app.terminate()

            launch(["-SHARED-SEED", "-SHARED-SEED-ROLE", "editor"])
            if forest {
                app.buttons["home.settings"].tap()
                app.buttons["settings.appearance"].tap()
                app.buttons["appearance.forest"].tap()
                app.buttons["settings.back"].tap()
                app.buttons["settings.back"].tap()
            }
            openLisbon()
            openInvite()
            waitForLinks()
            shot("invite-editor-\(suffix)")
            app.terminate()
        }
    }
}

// MARK: - Helpers

private extension SharedInviteUITests {
    func launch(_ arguments: [String] = []) {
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

    /// A menu item by its identifier, or by its words.
    func menuItem(_ identifier: String, _ label: String) -> XCUIElement {
        let byID = app.buttons[identifier].firstMatch
        return byID.waitForExistence(timeout: 3) ? byID : app.buttons[label].firstMatch
    }

    func newSharedCollection() {
        let tile = app.buttons["collection.new"]
        reveal(tile)
        tile.tap()
        menuItem("collection.new.shared", "New shared collection").tap()
    }

    func openLisbon() {
        let lisbon = any("shared.collection.Lisbon")
        reveal(lisbon)
        lisbon.tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 5))
    }

    func openInvite() {
        let menu = any("shared.menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        menuItem("shared.menu.invite", "Invite").tap()
        XCTAssertTrue(any("shared.invite.title").waitForExistence(timeout: 5))
    }

    func link(_ role: String) -> XCUIElement { any("shared.invite.\(role).link") }

    func waitForLinks(file: StaticString = #filePath, line: UInt = #line) {
        let loaded = NSPredicate(format: "label CONTAINS 'share.miranote.test/s/'")
        for role in ["editor", "viewer"] {
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: link(role))],
                                            timeout: 8), .completed, "\(role) link", file: file, line: line)
        }
    }

    /// The profile's name, set as the writer would on the Profile screen.
    func setProfileName(_ name: String) {
        app.buttons["home.profile"].tap()
        app.buttons["profile.edit"].tap()
        let field = app.textFields["profile.sheet.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["profile.sheet.save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        app.buttons["settings.back"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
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
