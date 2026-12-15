import XCTest

/// api #95 step 6: Settings > Delete account. The sheet says what is
/// deleted and what stays, that a subscription is not cancelled, and
/// links to Apple's subscriptions page; Delete asks to confirm, then the
/// mock Apple and accounts service answer (-UITEST). Pages stay.
final class DeleteAccountUITests: XCTestCase {
    private var app: XCUIApplication!
    static let sharedPoint = """
    Pages you added to shared collections are deleted from MiraNote and disappear for the other members. \
    Shared collections you own pass to the editor who joined first, or are deleted if there is no editor.
    """

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    private var home: XCUIElement { app.buttons.matching(NSPredicate(format: "label == 'Home'")).firstMatch }

    private func openSettings() {
        if !app.buttons["home.settings"].exists { home.tap() }
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.buttons["settings.appearance"].waitForExistence(timeout: 5))
    }

    /// The sheet, then Delete and the alert's Delete.
    private func deleteAccount() {
        let delete = app.buttons["settings.deleteAccount"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(app.staticTexts["What is deleted"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["What is kept"].exists, "AI usage is kept unlinked, not deleted")
        XCTAssertTrue(app.staticTexts["What stays"].exists)
        XCTAssertTrue(app.staticTexts["Your subscription"].exists)
        // ios #321, design.md 9.1: what happens to shared content.
        XCTAssertTrue(app.staticTexts["What is deleted from shared collections"].exists)
        // Over XCUI's 128-character identifier limit: matched by label.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", Self.sharedPoint)).firstMatch.exists,
                      "the shared point's text")
        XCTAssertTrue(app.links["deleteAccount.manageSubscriptions"].exists
                      || app.buttons["deleteAccount.manageSubscriptions"].exists, "Apple's subscriptions page")
        app.buttons["deleteAccount.delete"].tap()
        let alert = app.alerts["Delete your account?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3), "Delete asks to confirm first")
        alert.buttons["Delete"].tap()
    }

    private func writeAPage(_ words: String) {
        let journal = app.buttons["collection.Daily Log"]
        XCTAssertTrue(journal.waitForExistence(timeout: 5))
        journal.tap()
        app.buttons["note.add"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
        app.buttons["keyboard.done"].tap()
        app.buttons["nav.trailing"].tap()
        XCTAssertTrue(app.buttons["note.\(words)"].waitForExistence(timeout: 8))
    }

    func testDeletingTheAccountSignsOutAndKeepsThePages() {
        launch(["-SHARED-SEED"])
        app.expectSharedCollections(1)
        writeAPage("lantern festival")
        openSettings()
        XCTAssertTrue(app.staticTexts["settings.signedIn"].waitForExistence(timeout: 5))

        deleteAccount()

        let done = app.staticTexts["deleteAccount.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8), "the sheet says the account is deleted")
        XCTAssertFalse(app.staticTexts["deleteAccount.appleNotRevoked"].exists, "Apple was told")
        app.buttons["deleteAccount.close"].tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings.signIn"].waitForExistence(timeout: 5), "Settings shows signed out")
        XCTAssertFalse(app.buttons["settings.deleteAccount"].exists)

        app.buttons["settings.back"].tap()
        app.expectSharedCollections(0)
        let journal = app.buttons["collection.Daily Log"]
        XCTAssertTrue(journal.waitForExistence(timeout: 5))
        journal.tap()
        XCTAssertTrue(app.buttons["note.lantern festival"].waitForExistence(timeout: 5), "the page is still here")
    }

    /// Deleted, but Apple was not told (api #116's 502/503 with
    /// `deleted: true`): done, plus how to remove MiraNote from Sign in
    /// with Apple by hand.
    func testDeletedWithoutAppleToldSaysHowToRemoveTheLink() {
        launch(["-DELETE-ACCOUNT-APPLE-NOT-TOLD"])
        openSettings()
        deleteAccount()
        XCTAssertTrue(app.staticTexts["deleteAccount.done"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["deleteAccount.appleNotRevoked"].exists)
        app.buttons["deleteAccount.close"].tap()
        XCTAssertTrue(app.buttons["settings.signIn"].waitForExistence(timeout: 5), "Settings shows signed out")
    }

    func testCancelOnTheAlertDeletesNothing() {
        launch()
        openSettings()
        XCTAssertTrue(app.staticTexts["settings.signedIn"].waitForExistence(timeout: 5))
        app.buttons["settings.deleteAccount"].tap()
        XCTAssertTrue(app.buttons["deleteAccount.delete"].waitForExistence(timeout: 5))
        app.buttons["deleteAccount.delete"].tap()
        let alert = app.alerts["Delete your account?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["Cancel"].tap()
        app.buttons["deleteAccount.cancel"].tap()
        XCTAssertTrue(app.staticTexts["settings.signedIn"].waitForExistence(timeout: 5), "still signed in")
    }

    /// A build that names no accounts service (every shipped build until
    /// api #95 step 7): even with our tokens on the phone, Settings has no
    /// ACCOUNT card, so nothing offers to delete an account.
    func testABuildWithoutAnAccountsServiceOffersNoDelete() {
        launch(["-NO-ACCOUNTS"])
        openSettings()
        XCTAssertTrue(app.buttons["settings.language"].exists, "Settings is up")
        XCTAssertFalse(app.staticTexts["settings.signedIn"].exists, "no ACCOUNT card")
        XCTAssertFalse(app.buttons["settings.deleteAccount"].exists)
        // Nor the shared point (ios #321): it shows only where sharing is.
        XCTAssertFalse(app.staticTexts["What is deleted from shared collections"].exists)
    }

    /// A 401 is also what the server answers once the account is deleted
    /// (an earlier try whose answer was lost, another device): the sheet
    /// does not say nothing was deleted, offers no Try again, and Settings
    /// shows signed out.
    func testAnEndedSignInSaysToSignInAgainAndOffersNoRetry() {
        launch(["-DELETE-ACCOUNT-ENDED", "-SHARED-SEED"])
        app.expectSharedCollections(1)
        openSettings()
        deleteAccount()

        let error = app.staticTexts["deleteAccount.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        XCTAssertTrue(error.label.contains("Sign in again"), error.label)
        XCTAssertFalse(error.label.contains("nothing was deleted"), error.label)
        XCTAssertFalse(app.buttons["deleteAccount.delete"].exists, "signed out, a try cannot reach the server")
        app.buttons["deleteAccount.cancel"].tap()
        XCTAssertTrue(app.buttons["settings.signIn"].waitForExistence(timeout: 5), "the dead tokens are gone")
        app.buttons["settings.back"].tap()
        app.expectSharedCollections(0)
    }

    func testOfflineSaysNothingWasDeletedAndKeepsTheSignIn() {
        launch(["-DELETE-ACCOUNT-OFFLINE"])
        openSettings()
        deleteAccount()

        let error = app.staticTexts["deleteAccount.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        XCTAssertTrue(error.label.contains("nothing was deleted"), error.label)
        XCTAssertTrue(app.buttons["deleteAccount.delete"].label.contains("Try again"))
        app.buttons["deleteAccount.cancel"].tap()
        XCTAssertTrue(app.staticTexts["settings.signedIn"].waitForExistence(timeout: 5), "still signed in")
        XCTAssertTrue(app.buttons["settings.deleteAccount"].exists)
    }
}
