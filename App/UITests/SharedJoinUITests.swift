import UIKit
import XCTest

/// ios #318 (IOS-3) on the in-memory server (`-SHARED-LINKS`): a share
/// link opened at launch (`-OPEN-URL`, the handler `.onOpenURL` calls) or
/// while the app runs (`XCUIDevice.shared.system.open`, through iOS and
/// the `miranote` scheme). The join sheet signed in, signed out through
/// sign-in and the name, a member straight in, design.md 1.2's refusals;
/// a link waits for the editor; Join with a link by paste; and a build
/// without sharing says so and changes nothing.
final class SharedJoinUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Joining

    func testAnEditorLinkShowsTheInviteAndJoinOpensTheCollection() {
        open("https://share.miranote.app/s/" + token("porto_editor"))
        XCTAssertTrue(any("shared.join.title").waitForExistence(timeout: 8))
        XCTAssertEqual(any("shared.join.title").label, "Porto")
        XCTAssertEqual(any("shared.join.invited").label, "Ann Lee invited you to add pages")
        let counts = any("shared.join.counts").label
        XCTAssertTrue(counts.contains("2 members") && counts.contains("2 pages"), counts)
        XCTAssertTrue(any("shared.join.cover").waitForExistence(timeout: 5), "the newest page's snapshot")
        XCTAssertTrue(app.buttons["shared.join.notNow"].exists)

        app.buttons["shared.join.join"].tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 8), "the collection opens")
        XCTAssertTrue(app.staticTexts["Porto"].exists)
        XCTAssertTrue(app.staticTexts["2 pages"].exists, "pulled")
        XCTAssertTrue(any("shared.menu").exists, "an editor's menu")
        XCTAssertFalse(any("shared.join.title").exists)
        app.buttons.matching(NSPredicate(format: "label == 'Home'")).firstMatch.tap()
        reveal(any("shared.collection.Porto"))
        XCTAssertEqual(any("debug.sharedCollections").label, "2", "Sintra and Porto")
    }

    func testAViewerLinkInvitesToViewAndJoinsAsAViewer() {
        open("miranote://s/" + token("porto_viewer"))
        let invited = any("shared.join.invited")
        XCTAssertTrue(invited.waitForExistence(timeout: 8))
        XCTAssertEqual(invited.label, "Ann Lee invited you to view")
        app.buttons["shared.join.join"].tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 8))
        XCTAssertTrue(any("shared.members").exists)
        // Since ios #321 a viewer's menu holds Leave alone.
        any("shared.menu").tap()
        XCTAssertTrue(app.buttons["shared.menu.leave"].firstMatch.waitForExistence(timeout: 3), "Leave")
        XCTAssertFalse(app.buttons["shared.menu.invite"].exists, "a viewer has no Invite")
    }

    func testAnOwnerWithNoNameReadsWithoutOne() {
        open("miranote://s/" + token("evora_viewer"))
        let invited = any("shared.join.invited")
        XCTAssertTrue(invited.waitForExistence(timeout: 8))
        XCTAssertEqual(invited.label, "You're invited to view")
        XCTAssertFalse(any("shared.join.cover").exists, "no pages, no cover: the placeholder")
        app.buttons["shared.join.notNow"].tap()
        XCTAssertTrue(invited.waitForNonExistence(timeout: 5))
        XCTAssertEqual(any("debug.sharedCollections").label, "1", "Not now joins nothing")
    }

    func testSignedOutSignInThenTheNameThenTheCollection() {
        open("miranote://s/" + token("porto_editor"), ["-SIGN-IN-ASK", "-SHARED-NO-NAME"])
        let signIn = app.buttons["shared.join.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 8), "the public invite")
        XCTAssertEqual(signIn.label, "Sign in with Apple to join")
        XCTAssertFalse(app.buttons["shared.join.join"].exists)
        signIn.tap()
        let apple = app.buttons["signIn.apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 5), "the sign-in sheet")
        apple.tap()
        let name = app.textFields["shared.name.field"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "then How should others see you?")
        XCTAssertTrue(any("shared.rules").exists)
        XCTAssertFalse(app.buttons["shared.name.continue"].isEnabled)
        name.tap()
        name.typeText("Mia Chen")
        app.buttons["shared.name.continue"].tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 8), "then the join")
        XCTAssertTrue(app.staticTexts["Porto"].exists)
    }

    func testAMemberGoesStraightToTheCollection() {
        open("miranote://s/" + token("sintra_viewer"))
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Sintra"].exists)
        XCTAssertTrue(any("shared.menu").exists, "still an editor, not the link's viewer")
        XCTAssertFalse(app.buttons["shared.join.join"].exists, "no invite")
    }

    // MARK: What goes wrong (design.md 1.2)

    func testExpiredResetAndDeletedLinksNoLongerWork() {
        for name in ["porto_expired", "porto_reset", "deleted"] {
            open("miranote://s/" + token(name))
            expectProblem("This link no longer works. Ask whoever sent it for a new one.", name)
            XCTAssertFalse(app.buttons["shared.join.retry"].exists, name)
            app.buttons["shared.join.ok"].tap()
            XCTAssertTrue(any("shared.join.problem").waitForNonExistence(timeout: 5))
            app.terminate()
        }
    }

    func testRemovedFullAndSuspendedSayWhy() {
        let cases = [("faro_editor", [String](), "You can't join this collection."),
                     ("braga_editor", [], "This collection is full."),
                     ("porto_editor", ["-SHARED-SUSPENDED"], "Your sharing is suspended."),
                     ("porto_editor", ["-SHARED-JOIN-LIMIT"], "You can be in up to 100 shared collections.")]
        for (name, arguments, words) in cases {
            open("miranote://s/" + token(name), arguments)
            let join = app.buttons["shared.join.join"]
            XCTAssertTrue(join.waitForExistence(timeout: 8), name)
            join.tap()
            expectProblem(words, name)
            app.terminate()
        }
    }

    func testOfflineSaysSoAndTryAgainShowsTheInvite() {
        open("miranote://s/" + token("porto_editor"), ["-SHARED-LINK-OFFLINE"])
        expectProblem("You're offline. Connect and try again.")
        app.buttons["shared.join.retry"].tap()
        XCTAssertTrue(app.buttons["shared.join.join"].waitForExistence(timeout: 8))
    }

    func testRateLimitedSaysWaitAndTryAgainJoins() {
        open("miranote://s/" + token("porto_editor"), ["-SHARED-JOIN-RATE"])
        let join = app.buttons["shared.join.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 8))
        join.tap()
        expectProblem("Too many tries. Try again in a little while.")
        app.buttons["shared.join.retry"].tap()
        XCTAssertTrue(any("shared.collection.screen").waitForExistence(timeout: 8), "the second try joins")
        XCTAssertTrue(app.staticTexts["Porto"].exists)
    }

    func testALinkCutShortNoLongerWorksAndOtherLinksAreIgnored() {
        open("miranote://s/Xb3k")
        expectProblem("This link no longer works. Ask whoever sent it for a new one.")
        app.terminate()

        open("https://example.com/s/" + token("porto_editor"))
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        XCTAssertFalse(any("shared.join.title").waitForExistence(timeout: 3), "not ours")
    }

    // MARK: A busy app

    func testALinkArrivingWhileTheEditorIsUpOpensAfterItCloses() {
        launch(["-SHARED-LINKS"])
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        let home = app.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 5), "the editor")
        deliver("miranote://s/" + token("porto_editor"))
        XCTAssertFalse(any("shared.join.title").waitForExistence(timeout: 4), "the link waits for the editor")
        XCTAssertTrue(home.exists, "the editor is still up")
        home.tap()
        XCTAssertTrue(any("shared.join.title").waitForExistence(timeout: 8), "then the join sheet")
        XCTAssertEqual(any("shared.join.title").label, "Porto")
    }

    // MARK: Join with a link

    func testJoinWithALinkByPaste() {
        launch(["-SHARED-LINKS"])
        UIPasteboard.general.string = "Lisbon, May"
        openPasteSheet()
        pasteButton.tap()
        let problem = any("shared.paste.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(problem.label, "That isn't a MiraNote link.")

        UIPasteboard.general.string = "Join Porto: https://share.miranote.app/s/" + token("porto_viewer")
        pasteButton.tap()
        XCTAssertTrue(any("shared.join.title").waitForExistence(timeout: 8), "the join sheet")
        XCTAssertEqual(any("shared.join.invited").label, "Ann Lee invited you to view")
    }

    // MARK: Builds without sharing

    func testWithoutSharingALinkSaysSoAndNothingElseChanges() {
        open("miranote://s/" + token("porto_editor"), ["-NO-ACCOUNTS"])
        let alert = app.alerts["Sharing isn't available in this build yet."]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        let tile = app.buttons["collection.new"]
        reveal(tile)
        tile.tap()
        XCTAssertTrue(app.alerts["New collection"].waitForExistence(timeout: 5), "no menu, so no Join with a link")
        XCTAssertFalse(app.buttons["Join with a link"].exists)
    }

    // MARK: Screenshots for review (SHOTS_DIR)

    func testShots() {
        for forest in [false, true] {
            let suffix = forest ? "forest" : "system"
            for (name, shotName, arguments) in [("porto_editor", "join-editor", [String]()),
                                                ("porto_viewer", "join-viewer", []),
                                                ("porto_editor", "join-signed-out", ["-SIGN-IN-ASK"]),
                                                ("porto_expired", "join-link-gone", [])] {
                launch(["-SHARED-LINKS"] + arguments)
                if forest { useForest() }
                deliver("miranote://s/" + token(name))
                let shown = shotName == "join-link-gone" ? any("shared.join.problem") : any("shared.join.title")
                XCTAssertTrue(shown.waitForExistence(timeout: 8), shotName)
                _ = any("shared.join.cover").waitForExistence(timeout: 3)
                shot("\(shotName)-\(suffix)")
                app.terminate()
            }
            launch(["-NO-ACCOUNTS"])
            if forest { useForest() }
            deliver("miranote://s/" + token("porto_editor"))
            XCTAssertTrue(app.alerts["Sharing isn't available in this build yet."].waitForExistence(timeout: 8))
            shot("not-available-\(suffix)")
            app.terminate()
        }
    }
}

// MARK: - Helpers

private extension SharedJoinUITests {
    /// As the app's `UITestSharedLinks.token`: the name padded to 43.
    func token(_ name: String) -> String {
        name + String(repeating: "_", count: 43 - name.count)
    }

    func launch(_ arguments: [String]) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
    }

    /// Launches with `url` opened as iOS would hand it over.
    func open(_ url: String, _ arguments: [String] = []) {
        launch(["-SHARED-LINKS", "-OPEN-URL", url] + arguments)
    }

    /// Opens `url` through iOS while the app runs, as a tap on the link
    /// would (`XCUIApplication.open` relaunches the app instead).
    func deliver(_ url: String) {
        XCUIDevice.shared.system.open(URL(string: url)!)
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 2) { open.tap() }
    }

    func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func expectProblem(_ words: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let problem = any("shared.join.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 8), message, file: file, line: line)
        XCTAssertEqual(problem.label, words, message, file: file, line: line)
    }

    /// Scrolls Home until `element` can be tapped (its grid is lazy).
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<6 {
            if element.waitForExistence(timeout: 2), element.isHittable { return }
            app.swipeUp()
        }
        XCTFail("\(element) is not on screen", file: file, line: line)
    }

    func openPasteSheet() {
        let tile = app.buttons["collection.new"]
        reveal(tile)
        tile.tap()
        let item = app.buttons["collection.new.join"].firstMatch
        (item.waitForExistence(timeout: 3) ? item : app.buttons["Join with a link"].firstMatch).tap()
        XCTAssertTrue(any("shared.paste.title").waitForExistence(timeout: 5))
    }

    /// The system's Paste button, by its identifier or its word.
    var pasteButton: XCUIElement {
        let byID = app.buttons["shared.paste.button"].firstMatch
        return byID.exists ? byID : app.buttons["Paste"].firstMatch
    }

    func useForest() {
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 8))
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
