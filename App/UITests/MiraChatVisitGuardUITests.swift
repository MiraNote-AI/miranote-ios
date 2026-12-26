import XCTest

/// The Mira chat's visit when its covers swap on a slow device, when
/// something else opens in between, or when there is no chat (#293, #299);
/// and its photos after the app was killed.
final class MiraChatVisitGuardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
    }

    private var startAMemory: XCUIElement { app.buttons["Start a memory"] }

    private func assertHomeUsable(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let usable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: startAMemory)
        XCTAssertEqual(XCTWaiter().wait(for: [usable], timeout: 5), .completed, message, file: file, line: line)
    }

    // On a slow device the chat takes longer to come up than any fixed
    // wait: Reading goes from under it only once it is all the way up, so
    // Home never shows under the rising chat.
    func testBackFromAFoundPageOnASlowDeviceNeverShowsHome() {
        launch("-ANIMATION_SPEED", "0.2")
        app.askFromHome("noodle shop")
        let hit = app.buttons["chat.hit.Lunch by the river"]
        XCTAssertTrue(hit.waitForExistence(timeout: 15))
        hit.tap()
        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 15))
        let shownBefore = app.settledHomeFrames()
        XCTAssertGreaterThan(shownBefore, 0, "the app counts Home's frames (it showed at launch)")
        back.tap()
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 15), "Back returns to the chat")
        XCTAssertTrue(app.staticTexts["noodle shop"].exists, "with its messages")
        XCTAssertEqual(app.settledHomeFrames(), shownBefore, "Home never showed while the chat came up")

        app.buttons["chat.home"].tap()
        XCTAssertTrue(app.homeAsk.waitForExistence(timeout: 15), "the chat's Home pill goes home")
        XCTAssertFalse(back.exists, "the page went from under the chat")
    }

    // An editor the chat opened is left, and before the chat is back
    // another cover opens (a push story, "Start a memory"): it stays, not
    // swapped for the chat.
    func testACoverOpenedAsTheChatsEditorGoesIsNotSwappedForTheChat() {
        launch("-COVER_IN_CHAT_GAP")
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))
        app.buttons["nav.leading"].tap()

        let blankPage = app.buttons["mode.text"]
        XCTAssertTrue(blankPage.waitForExistence(timeout: 5), "the other cover opens: a blank page")
        XCTAssertFalse(app.staticTexts["Drafted by Mira"].exists, "not the chat's page")
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 2), "the chat does not take its place")
        XCTAssertTrue(blankPage.isHittable, "the blank page is still up")

        // The visit ended with the return it skipped (#307): neither leaving
        // that cover nor a page pushed and popped on Home brings it back.
        app.buttons["nav.leading"].tap()
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 3), "leaving it goes to Home, not the chat")
        assertHomeUsable("Home is up once the other cover is left")
        app.buttons["collection.Daily Log"].tap()
        XCTAssertTrue(app.buttons["Home"].waitForExistence(timeout: 5))
        app.buttons["Home"].tap()
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 3), "nor does a page popped on Home")
        assertHomeUsable("Home is up after the pop")
    }

    // #381: the draft the chat's editor kept has its toast due while another
    // cover is up: it is held, not spent on Home under that cover, and
    // shows, and VoiceOver hears it, once the cover is left.
    func testKeptAsDraftWaitsForTheCoverOpenedAsTheEditorWent() {
        launch("-COVER_IN_CHAT_GAP")
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))
        app.buttons["nav.leading"].tap()

        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5), "the other cover opens: a blank page")
        XCTAssertFalse(app.staticTexts["Drafted by Mira"].exists, "not the chat's page")
        // Longer than the toast's two seconds.
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(app.announced.contains("Kept as draft"), "VoiceOver hears no toast that is not shown")

        app.buttons["nav.leading"].tap()
        // The toast lives two seconds: looked for without a pause.
        let toast = app.descendants(matching: .any).matching(identifier: "draft.toast").firstMatch
        var overHome = false
        let deadline = Date().addingTimeInterval(5)
        while !overHome, Date() < deadline {
            overHome = toast.exists && toast.isHittable && startAMemory.exists
        }
        XCTAssertTrue(overHome, "the toast shows on Home once the other cover is left")
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5), "for its two seconds")
        XCTAssertEqual(app.announced.filter { $0 == "Kept as draft" }, ["Kept as draft"], "VoiceOver hears it once")
    }

    // The same with a page pushed on Home in the gap: its Back goes to
    // Home, not to the old chat (#307).
    func testAPagePushedAsTheChatsEditorGoesEndsTheVisit() {
        launch("-COVER_IN_CHAT_GAP", "page")
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))
        app.buttons["nav.leading"].tap()

        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the page pushed in the gap is up")
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 2), "no chat over it")
        back.tap()
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 3), "its Back goes to Home, not the chat")
        assertHomeUsable("Home is up once the page is left")
    }

    // The chat's Canvas pill is tapped, and before the chat's cover is gone
    // another cover opens (a push story, "Start a memory"): it stays, not
    // swapped for the blank canvas (#299).
    func testACoverOpenedAsTheChatOpensCanvasIsNotSwappedForCanvas() {
        launch("-COVER_IN_CHAT_SWAP_GAP")
        app.homeAsk.tap()
        XCTAssertTrue(app.chatField.waitForExistence(timeout: 5))
        app.buttons["chat.canvas"].tap()

        XCTAssertTrue(app.staticTexts["Warm dumplings"].waitForExistence(timeout: 5),
                      "the other cover opens: an existing page")
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 2), "the chat does not take its place")
        XCTAssertTrue(app.staticTexts["Warm dumplings"].exists, "the other cover is still up")
    }

    // A page found in the chat is tapped, and before the chat's cover is
    // gone another cover opens: it stays, not swapped for the found page
    // (#299).
    func testACoverOpenedAsTheChatOpensAFoundPageIsNotSwappedForThePage() {
        launch("-COVER_IN_CHAT_SWAP_GAP")
        app.askFromHome("noodle shop")
        let hit = app.buttons["chat.hit.Lunch by the river"]
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        hit.tap()

        XCTAssertTrue(app.staticTexts["Warm dumplings"].waitForExistence(timeout: 5),
                      "the other cover opens: an existing page")
        XCTAssertFalse(app.buttons["reading.back"].waitForExistence(timeout: 2), "the found page does not open")
        XCTAssertTrue(app.staticTexts["Warm dumplings"].exists, "the other cover is still up")
    }

    // A page Mira drafted is opened from its card, and before the chat's
    // cover is gone another cover opens: it stays, not swapped for the
    // draft (#299).
    func testACoverOpenedAsTheChatOpensADraftIsNotSwappedForTheDraft() {
        launch("-COVER_IN_CHAT_SWAP_GAP")
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()

        XCTAssertTrue(app.staticTexts["Warm dumplings"].waitForExistence(timeout: 5),
                      "the other cover opens: an existing page")
        XCTAssertFalse(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 2), "not the chat's draft")
        XCTAssertTrue(app.staticTexts["Warm dumplings"].exists, "the other cover is still up")
    }

    // The chat's Canvas pill is tapped, and before the chat's cover is gone
    // a page is pushed on Home (a kept push's page): it stays, no blank
    // canvas over it, and its Back goes to Home, not the old chat (#299).
    func testAPagePushedAsTheChatOpensCanvasIsNotCoveredByCanvas() {
        launch("-COVER_IN_CHAT_SWAP_GAP", "page")
        app.homeAsk.tap()
        XCTAssertTrue(app.chatField.waitForExistence(timeout: 5))
        app.buttons["chat.canvas"].tap()

        XCTAssertFalse(app.buttons["mode.text"].waitForExistence(timeout: 3), "no blank canvas over the page")
        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the page pushed in the gap is up")
        XCTAssertTrue(back.isHittable, "and usable")
        XCTAssertTrue(app.staticTexts["Warm dumplings"].exists, "the shelf page, not one the chat found")
        back.tap()
        assertHomeUsable("its Back goes to Home")
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 2), "not to the old chat")
    }

    // The chat's Canvas gave way to a cover opened in the gap: the chat is
    // over. Neither leaving that cover nor a page pushed and popped on Home
    // brings the old chat back (#299; #307 for the chat's return).
    func testAChatWhoseCanvasGaveWayToAnotherCoverDoesNotComeBack() {
        launch("-COVER_IN_CHAT_SWAP_GAP")
        app.homeAsk.tap()
        XCTAssertTrue(app.chatField.waitForExistence(timeout: 5))
        app.buttons["chat.canvas"].tap()
        XCTAssertTrue(app.staticTexts["Warm dumplings"].waitForExistence(timeout: 5), "the other cover opens")

        app.buttons["nav.leading"].tap()
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 3), "leaving it goes to Home, not the chat")
        assertHomeUsable("Home is up once the other cover is left")
        app.buttons["collection.Daily Log"].tap()
        XCTAssertTrue(app.buttons["Home"].waitForExistence(timeout: 5))
        app.buttons["Home"].tap()
        XCTAssertFalse(app.buttons["chat.home"].waitForExistence(timeout: 3), "nor does a page popped on Home")
        assertHomeUsable("Home is up after the pop")
    }

    // The chat's cover with no chat to show (no tap reaches it) closes
    // itself: Home is not left under an empty cover.
    func testAChatCoverWithNoChatClosesItself() {
        launch("-STRAY_CHAT", "cover")
        Thread.sleep(forTimeInterval: 1)
        assertHomeUsable("the empty cover went")
        startAMemory.tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5), "Home works")
    }

    // A page that goes back to a chat there is none of (no tap reaches
    // it): its Back is a plain Back, to Home, not to an empty cover.
    func testBackFromAChatPageWithNoChatGoesHome() {
        launch("-STRAY_CHAT", "page")
        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
        assertHomeUsable("Back went to Home")
        XCTAssertFalse(back.exists)
    }

    // Photos a chat sent before the app was killed go at the next launch:
    // no chat comes back to them.
    func testChatPhotosLeftByAKilledLaunchGoAtTheNext() {
        launch("-CAMERA_COVER")
        app.askFromHome("noodle shop")
        XCTAssertTrue(app.buttons["chat.hit.Lunch by the river"].waitForExistence(timeout: 8))
        app.buttons["chat.plus"].tap()
        app.buttons["chat.tray.camera"].tap()
        XCTAssertTrue(app.buttons["camera.stub.use"].waitForExistence(timeout: 5))
        app.buttons["camera.stub.use"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat.staged.0"].waitForExistence(timeout: 5))
        app.buttons["chat.send"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat.message.photo"].waitForExistence(timeout: 5))
        let files = app.staticTexts["debug.chatPhotoFiles"].firstMatch
        expectation(for: NSPredicate(format: "label == '1'"), evaluatedWith: files)
        waitForExpectations(timeout: 3)

        // Killed in the middle of the chat, then opened again.
        app.terminate()
        launch()
        let leftBehind = app.staticTexts["debug.chatPhotosLeftBehind"].firstMatch
        XCTAssertTrue(leftBehind.waitForExistence(timeout: 8))
        XCTAssertEqual(leftBehind.label, "0", "the killed launch's photos are gone")
    }
}
