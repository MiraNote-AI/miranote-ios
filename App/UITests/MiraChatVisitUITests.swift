import XCTest

/// A page opened from Home's Mira chat goes back to the chat as it was
/// (#277): the conversation lives in memory for one chat visit.
final class MiraChatVisitUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITEST"]
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // #277: Back from a page the chat found returns to the chat as it was,
    // its messages there and scrolled where the user was. The chat's Home
    // pill ends it: the ask bar then opens an empty chat.
    func testBackFromAFoundPageReturnsToTheChatAsItWas() {
        // The found page sits far below the top, and far above the end.
        app.askFromHome("first walk")
        for words in ["second walk", "third walk", "fourth walk", "fifth walk", "noodle shop",
                      "sixth walk", "seventh walk", "eighth walk", "ninth walk"] {
            sendInChat(words)
        }
        let hit = app.buttons["chat.hit.Lunch by the river"]
        for _ in 0..<12 where !hit.isHittable {
            app.scrollViews.firstMatch.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(hit.isHittable, "scrolled up to the found page")
        XCTAssertFalse(app.staticTexts["ninth walk"].isHittable, "the latest turn is out of view")
        hit.tap()

        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 8), "the hit opens reading mode")
        back.tap()
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 5), "Back returns to the chat")
        XCTAssertTrue(app.staticTexts["ninth walk"].exists, "with its messages")
        let inView = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: hit)
        XCTAssertEqual(XCTWaiter().wait(for: [inView], timeout: 3), .completed, "where the user was")

        app.buttons["chat.home"].tap()
        XCTAssertTrue(app.homeAsk.waitForExistence(timeout: 5), "the chat's Home pill goes home")
        app.homeAsk.tap()
        XCTAssertTrue(app.chatField.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["noodle shop"].exists, "the ask bar opens a new chat")
    }

    // #277, #293: the edge swipe from a page the chat found goes back to
    // the chat as Back does: Home never shows on the way, neither under
    // the dragged page nor before the chat is up.
    func testSwipingBackFromAFoundPageReturnsToTheChatWithoutShowingHome() {
        app.askFromHome("noodle shop")
        let hit = app.buttons["chat.hit.Lunch by the river"]
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        hit.tap()
        let back = app.buttons["reading.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        let shownBefore = app.settledHomeFrames()
        XCTAssertGreaterThan(shownBefore, 0, "the app counts Home's frames (it showed at launch)")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        // What a test can look at once the swipe is done: Home's own
        // content is never hittable.
        var homeSeen: [String] = []
        let start = Date()
        while Date().timeIntervalSince(start) < 2 {
            for element in [app.buttons["Start a memory"], app.homeAsk] where element.exists && element.isHittable {
                homeSeen.append(String(format: "%@ at %.2fs", element.identifier, Date().timeIntervalSince(start)))
            }
        }
        XCTAssertEqual(homeSeen, [], "Home is never hittable after the swipe")
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 5), "the swipe returns to the chat")
        XCTAssertTrue(app.staticTexts["noodle shop"].exists, "with its messages")
        // And during it, frame by frame, as the app counts them.
        XCTAssertEqual(app.settledHomeFrames(), shownBefore, "Home never showed during the swipe")

        app.buttons["chat.home"].tap()
        XCTAssertTrue(app.homeAsk.waitForExistence(timeout: 5), "the chat's Home pill goes home")
        XCTAssertFalse(back.exists, "the page went from under the chat")
    }

    // #293: a chat draft left as a draft says "Kept as draft" over the
    // chat it goes back to, not on Home under it; VoiceOver hears it once.
    func testKeptAsDraftShowsOverTheChatItGoesBackTo() {
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))
        app.buttons["nav.leading"].tap()

        // The toast lives two seconds: looked for without a pause.
        let chat = app.buttons["chat.home"]
        let toast = app.descendants(matching: .any).matching(identifier: "draft.toast").firstMatch
        var overTheChat = false
        let deadline = Date().addingTimeInterval(5)
        while !overTheChat, Date() < deadline {
            overTheChat = chat.exists && chat.isHittable && toast.exists && toast.isHittable
        }
        XCTAssertTrue(overTheChat, "the toast shows on top of the chat, once the chat is back")
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5), "for its two seconds")
        XCTAssertEqual(app.announced.filter { $0 == "Kept as draft" }, ["Kept as draft"], "VoiceOver hears it once")
        XCTAssertTrue(app.staticTexts["draft me a noodle page"].exists, "back in the chat, as it was")
    }

    // #277: the editor a chat draft opened goes back to the chat from its
    // Home pill, and the card opens the page it kept, not another.
    func testTheEditorAChatDraftOpenedGoesBackToTheChat() {
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))
        app.buttons["nav.leading"].tap()
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 5), "Home in the editor returns to the chat")
        XCTAssertTrue(app.staticTexts["draft me a noodle page"].exists, "with its messages")

        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))
        app.buttons["nav.leading"].tap()
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 5))
        app.buttons["chat.home"].tap()
        app.buttons["collection.Daily Log"].tap()
        XCTAssertTrue(app.buttons["note.Drafted by Mira"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "note.Drafted by Mira").count, 1, "one page, kept once")
    }

    // #277 with #282: the card opens a page the chat already kept as a page
    // from the shelf. Emptied after a background autosave and left, it stays
    // on the shelf as it opened: the autosave is taken back to that page,
    // not off the shelf.
    func testAKeptChatPageEmptiedAfterAnAutosaveStaysOnTheShelf() {
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))
        app.buttons["nav.leading"].tap()
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 5), "kept, and back in the chat")

        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5), "the kept page opens")
        // Away and back: the background autosave files the page as it is.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        for words in ["warm broth, golden light", "Drafted by Mira"] { deleteBlock(words) }
        app.buttons["nav.leading"].tap()
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 5), "the emptied page goes back to the chat")

        app.buttons["chat.home"].tap()
        app.buttons["collection.Daily Log"].tap()
        let page = app.buttons["note.Drafted by Mira"]
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the kept page stays on the shelf")
        XCTAssertEqual(app.buttons.matching(identifier: "note.Drafted by Mira").count, 1, "once")
        page.tap()
        app.buttons["reading.edit"].tap()
        XCTAssertTrue(app.staticTexts["warm broth, golden light"].waitForExistence(timeout: 5), "as it opened")
    }

    /// Deletes the text block showing `words` from its long-press menu.
    private func deleteBlock(_ words: String) {
        // Home under the editor shows the filed page too (ios #354): the
        // editor's block is the full-size one.
        let matches = app.staticTexts.matching(identifier: words)
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 8))
        let block = matches.allElementsBoundByIndex.max { $0.frame.width < $1.frame.width } ?? matches.firstMatch
        // A tap below the block first, then the long press for its menu.
        block.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: 300)).tap()
        block.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        let before = matches.count
        app.buttons["Delete"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count < %d", before), object: matches)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "the block is gone")
    }

    private func sendInChat(_ words: String) {
        app.chatField.tap()
        app.chatField.typeText(words)
        app.buttons["chat.send"].tap()
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 5))
    }
}

extension XCUIApplication {
    /// The app's debug probes, as JSON: any scene's carries the
    /// launch-wide counts.
    private var debugStates: [[String: Any]] {
        descendants(matching: .any).matching(identifier: "debug.state").allElementsBoundByIndex.compactMap { probe in
            guard let data = probe.label.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
    }

    /// Frames Home has shown since launch (`HomeShowing`), once the probes
    /// have caught up with the screen (they redraw every 0.25 s).
    func settledHomeFrames() -> Int {
        Thread.sleep(forTimeInterval: 0.6)
        return debugStates.compactMap { $0["homeFrames"] as? Int }.max() ?? -1
    }

    /// Every line said to VoiceOver since launch.
    var announced: [String] {
        debugStates.compactMap { $0["announcements"] as? [String] }.max { $0.count < $1.count } ?? []
    }
}
