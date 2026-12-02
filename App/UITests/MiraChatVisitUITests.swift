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

    // #277: the edge swipe from a page the chat found goes back to the
    // chat too, not to Home.
    func testSwipingBackFromAFoundPageReturnsToTheChat() {
        app.askFromHome("noodle shop")
        let hit = app.buttons["chat.hit.Lunch by the river"]
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        hit.tap()
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 8))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(app.buttons["chat.home"].waitForExistence(timeout: 5), "the swipe returns to the chat")
        XCTAssertTrue(app.staticTexts["noodle shop"].exists, "with its messages")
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

    private func sendInChat(_ words: String) {
        app.chatField.tap()
        app.chatField.typeText(words)
        app.buttons["chat.send"].tap()
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 5))
    }
}
