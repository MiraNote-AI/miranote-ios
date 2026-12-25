import StoreKitTest
import XCTest

/// api #95 step 4: an action that finds its free allowance used up opens
/// the paywall, which says what Guideline 3.1.2 asks for; buying in the
/// local StoreKit session gives Plus and the action works again. Under
/// `-AI-LIMIT-REACHED` the text service answers the AI services' 429 quota
/// body until the writer has Plus (UITestLimitedText).
final class PaywallUITests: XCTestCase {
    private var app: XCUIApplication!
    private var session: SKTestSession!

    override func setUpWithError() throws {
        continueAfterFailure = false
        session = try SKTestSession(configurationFileNamed: "MiraNote")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        app = XCUIApplication()
        app.launchArguments = ["-UITEST", "-AI-LIMIT-REACHED"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    override func tearDownWithError() throws {
        session.clearTransactions()
        session = nil
        app = nil
    }

    private var field: XCUIElement { app.descendants(matching: .any)["canvas.textEditor"] }
    private var paywall: XCUIElement { app.staticTexts["paywall.title"] }

    private func startWriting(_ words: String) {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
    }

    private func expand() {
        if !app.buttons["style.ai.expand"].exists { app.openTextRow("style.ai") }
        app.buttons["style.ai.expand"].tap()
    }

    private func probeMax(_ key: String) -> Int {
        let probes = app.descendants(matching: .any).matching(identifier: "debug.state").allElementsBoundByIndex
        return probes.compactMap { probe -> Int? in
            guard let data = probe.label.data(using: .utf8),
                  let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return state[key] as? Int
        }.max() ?? -1
    }

    /// The text strip's line after a used-up free allowance.
    private var limitLine: XCUIElement {
        let words = "You've reached the free limit for this."
        return app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ OR value CONTAINS %@", words, words
        )).firstMatch
    }

    private func fieldValueContains(_ words: String, timeout: TimeInterval = 5) -> Bool {
        let reads = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", words), object: field)
        return XCTWaiter().wait(for: [reads], timeout: timeout) == .completed
    }

    func testLimitReachedOpensThePaywallWithItsDisclosures() {
        startWriting("noodle shop")
        expand()

        XCTAssertTrue(paywall.waitForExistence(timeout: 5), "the used-up allowance opens the paywall")
        XCTAssertTrue(app.staticTexts["paywall.disclosure"].exists, "auto-renewal is stated")
        // A Link reads as a button or as a link, by iOS version.
        XCTAssertTrue(app.links["paywall.terms"].exists || app.buttons["paywall.terms"].exists)
        XCTAssertTrue(app.links["paywall.privacy"].exists || app.buttons["paywall.privacy"].exists)
        XCTAssertTrue(app.buttons["paywall.restore"].exists)
        XCTAssertEqual(probeMax("plus"), 0)
        // VoiceOver reads each benefit once: the tick before it is
        // decoration (iOS reads the bare symbol as "Selected").
        let ticks = app.images.matching(identifier: "checkmark")
        XCTAssertEqual(ticks.count, 0, "the ticks are decoration: \(ticks.allElementsBoundByIndex.map(\.label))")
    }

    func testBuyingPlusInThePaywallLiftsTheLimit() throws {
        // From xcodebuild, storekitd on iOS 26.3 and later refuses the
        // configuration ("not installed for development") and StoreKit falls
        // back to the sandbox, where a purchase waits forever. iOS 26.2
        // accepts it, as does a run from Xcode after one Cmd+R.
        try XCTSkipIf(session.storefront != "USA", "storekitd refused the StoreKit configuration")
        startWriting("noodle shop")
        expand()
        XCTAssertTrue(paywall.waitForExistence(timeout: 5))
        let monthly = app.buttons["paywall.plan.ai.miranote.app.plus.monthly"]
        XCTAssertTrue(monthly.waitForExistence(timeout: 10), "the plans load from the StoreKit session")
        XCTAssertTrue(app.staticTexts["$5.99 a month"].exists, "price and period")
        XCTAssertTrue(app.staticTexts["Introductory offer: $2.99 a month for 2 months, then $5.99 a month."].exists,
                      "the offer and the price after it")

        monthly.tap()
        app.buttons["paywall.subscribe"].tap()

        XCTAssertTrue(paywall.waitForNonExistence(timeout: 15), "bought: the paywall closes")
        XCTAssertEqual(probeMax("plus"), 1)
        XCTAssertGreaterThanOrEqual(probeMax("plusSyncs"), 1, "the server was told")

        expand()
        XCTAssertTrue(fieldValueContains("(expanded draft -- mock)"), "with Plus the action works")
    }

    func testThePaywallClosesWithoutBuying() {
        startWriting("noodle shop")
        expand()
        XCTAssertTrue(paywall.waitForExistence(timeout: 5))

        app.buttons["paywall.close"].tap()

        XCTAssertTrue(paywall.waitForNonExistence(timeout: 5))
        XCTAssertEqual(probeMax("plus"), 0)
        XCTAssertTrue(field.exists, "the page is still there to write on")
        XCTAssertTrue(limitLine.waitForExistence(timeout: 3), "the caption says the free limit, not a retry")
    }

    /// #205 F6B: Send in the chat box while writing rewrites through the same
    /// text service, so a used-up allowance opens the paywall there too,
    /// and the caption above the rows says the limit once it closes.
    func testGoInTheChatBoxOpensThePaywallAndTheCaptionSaysTheLimit() {
        startWriting("noodle shop")
        let ask = app.descendants(matching: .any)["writing.ask"]
        ask.tap()
        ask.typeText("make it warmer")
        app.buttons["writing.send"].tap()

        XCTAssertTrue(paywall.waitForExistence(timeout: 5), "the used-up allowance opens the paywall")
        app.buttons["paywall.close"].tap()
        XCTAssertTrue(paywall.waitForNonExistence(timeout: 5))
        XCTAssertTrue(limitLine.waitForExistence(timeout: 3), "the caption says the free limit, not a retry")
        let mic = app.buttons["style.mic"].value as? String ?? ""
        XCTAssertTrue(mic.hasPrefix("You've reached the free limit for this."),
                      "VoiceOver hears it on the box's mic (#292): '\(mic)'")
        XCTAssertTrue(fieldValueContains("noodle shop"), "the block keeps its words")
        XCTAssertEqual(ask.value as? String, "make it warmer", "the ask stays, to send again")
    }

    /// #205 R5A: Mira painting a page meets a used-up allowance. The paywall
    /// opens; once it closes the painting's glow and Stop are gone, the
    /// composer is Apply again with the words back, and the caption over
    /// the row says the limit (G25). The page is untouched.
    func testALimitMidPaintingOpensThePaywallAndTheCaptionSaysIt() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.background"].waitForExistence(timeout: 5))
        app.openBackground()
        let words = app.textFields["background.apply.input"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        words.typeText("a soft sunset glow")
        app.buttons["background.apply"].tap()

        XCTAssertTrue(paywall.waitForExistence(timeout: 8), "the used-up allowance opens the paywall")
        app.buttons["paywall.close"].tap()
        XCTAssertTrue(paywall.waitForNonExistence(timeout: 5))
        let notice = app.staticTexts["background.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 3), "the caption over the row")
        XCTAssertTrue(notice.label.hasPrefix("You've reached the free limit for this."), notice.label)
        XCTAssertLessThanOrEqual(notice.frame.maxY, app.buttons["background.back"].frame.minY, "above the row")
        XCTAssertEqual(app.buttons["background.apply"].label, "Apply", "the composer is back to Apply")
        XCTAssertEqual(words.value as? String, "a soft sunset glow", "the words are back")
        XCTAssertFalse(app.staticTexts["background.status"].exists, "no longer painting")
        let probe = app.canvasProbe
        XCTAssertTrue(probe.label.contains("\"paintGlow\":\"\""), "the glow ended: \(probe.label)")
        XCTAssertTrue(probe.label.contains("\"backdrop\":\"\""), "the page is untouched: \(probe.label)")
        XCTAssertFalse(app.buttons["mira.keep"].exists, "no receipt")
    }

    /// A build that names no accounts service (Config/App.xcconfig as
    /// shipped): the same answer opens no paywall, and Settings has no PLUS
    /// card.
    func testABuildWithoutSignInOpensNoPaywallAndHasNoPlusCard() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-AI-LIMIT-REACHED", "-NO-ACCOUNTS"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        startWriting("noodle shop")
        expand()
        // The caption's words for a failed rewrite, whichever they are.
        let failed = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ OR label CONTAINS %@", "free limit", "Couldn't rewrite"
        )).firstMatch
        XCTAssertTrue(failed.waitForExistence(timeout: 5), "the 429 came back and the action failed")
        XCTAssertFalse(paywall.waitForExistence(timeout: 2), "no paywall")

        app.backToTextRow()

        app.buttons["keyboard.done"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 5))
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.buttons["settings.appearance"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["settings.plan"].exists, "no PLUS card")
        XCTAssertFalse(app.buttons["settings.seePlans"].exists)
        XCTAssertFalse(paywall.exists)
    }

    func testSettingsShowsTheFreePlanAndOpensThePaywall() {
        app.buttons["home.settings"].tap()
        let plan = app.staticTexts["settings.plan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        if !app.buttons["settings.seePlans"].isHittable { app.swipeUp() }
        XCTAssertEqual(plan.label, "Free plan")
        XCTAssertTrue(app.buttons["settings.restore"].exists, "Restore Purchases in Settings")

        app.buttons["settings.seePlans"].tap()

        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["paywall.title"].label, "MiraNote Plus")
    }

    // Each benefit's tick is ink: the dark pixels just before its words are
    // grey, not the accent's red.
    func testTheBenefitTicksAreInk() {
        app.buttons["home.settings"].tap()
        let seePlans = app.buttons["settings.seePlans"]
        XCTAssertTrue(seePlans.waitForExistence(timeout: 5))
        if !seePlans.isHittable { app.swipeUp() }
        seePlans.tap()
        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 5))
        sleep(1)
        let pixels = ScreenPixels()
        for words in ["More AI pictures and backgrounds every month", "A photo memory every day"] {
            let text = app.staticTexts[words]
            XCTAssertTrue(text.exists, words)
            // The 13 pt tick sits 8 before the words, on their first line.
            let box = CGRect(x: text.frame.minX - 26, y: text.frame.minY, width: 24, height: 20)
            let tick = pixels.colors(in: box).filter { ScreenPixels.luminance($0) < 0.3 }
            XCTAssertGreaterThan(tick.count, 8, "the tick is there: \(words)")
            let reddest = tick.map(ScreenPixels.chroma).max() ?? 0
            XCTAssertLessThanOrEqual(reddest, 40, "the tick is ink, not the accent: \(words)")
        }
    }
}
