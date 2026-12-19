import XCTest

/// #151: "How Mira uses AI" shows right before the first action that would
/// send page content, Not now sends nothing, Continue is kept, a Save sends
/// nothing (no page mood since #206) and withdrawing asks again. Other suites
/// launch consented; these launch with `-AI-CONSENT-ASK`. `aiSent` in the
/// debug probe counts the requests let past consent.
final class AIConsentUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: Helpers

    private func launch(asking: Bool, keep: Bool = false) {
        app.launchArguments = ["-UITEST"] + (asking ? ["-AI-CONSENT-ASK"] : []) + (keep ? ["-KEEP_SETTINGS"] : [])
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    private var sheet: XCUIElement { app.staticTexts["aiConsent.title"] }
    private var field: XCUIElement { app.descendants(matching: .any)["canvas.textEditor"] }

    private func startWriting(_ words: String) {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(words)
    }

    private func savePage(_ words: String) {
        startWriting(words)
        app.buttons["keyboard.done"].tap()
        app.buttons["Save"].tap()
    }

    private func openSettings() {
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.buttons["settings.appearance"].waitForExistence(timeout: 5))
    }

    private func backHome() {
        app.buttons["settings.back"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
    }

    private func openJar() {
        app.buttons["home.starJar"].tap()
        XCTAssertTrue(app.staticTexts["Star jar"].waitForExistence(timeout: 5))
    }

    /// The most requests any probe on screen counts (each scene has one).
    private var aiSent: Int { probeMax("aiSent") }

    /// The highest `key` any debug probe on screen reports.
    private func probeMax(_ key: String) -> Int {
        let probes = app.descendants(matching: .any).matching(identifier: "debug.state").allElementsBoundByIndex
        return probes.compactMap { probe -> Int? in
            guard let data = probe.label.data(using: .utf8),
                  let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return state[key] as? Int
        }.max() ?? -1
    }

    /// The line a cancelled action shows: why nothing happened.
    private var consentLine: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ OR value CONTAINS %@", "needs your OK", "needs your OK"
        )).firstMatch
    }

    private func fieldValueContains(_ words: String, timeout: TimeInterval = 5) -> Bool {
        let reads = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", words), object: field)
        return XCTWaiter().wait(for: [reads], timeout: timeout) == .completed
    }

    // MARK: Tests

    func testNotNowSendsNothingAndContinueIsNeverAskedAgain() {
        launch(asking: true)
        XCTAssertFalse(sheet.exists, "nothing at launch")
        startWriting("noodle shop")
        app.openTextRow("style.ai")
        app.buttons["style.ai.expand"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the first AI action asks")

        app.buttons["aiConsent.details"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["aiConsent.detailsList"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'DeepSeek'")).count > 0,
                      "Details names the providers")
        // #336: the beta's voice engine, now our own speech-to-text service
        // (api #190, funasr), with Whisper on our server and DeepSeek when it
        // does not answer. The recording alone: the context upload is off (#309).
        let voice = "Your recording goes from our server to our own speech-to-text service, which writes it "
            + "down. If it does not answer, our server writes it down and DeepSeek fixes mistakes."
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", voice))
            .firstMatch.exists, "Details says where a recording goes")

        app.buttons["aiConsent.notNow"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertFalse(fieldValueContains("(expanded draft -- mock)", timeout: 2), "Not now: no rewrite")
        XCTAssertTrue(consentLine.waitForExistence(timeout: 3), "the rewrite row says why")
        XCTAssertEqual(aiSent, 0, "Not now: nothing was sent")

        // Not now is not remembered: the next AI action asks again.
        app.buttons["style.ai.expand"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.buttons["aiConsent.continue"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(fieldValueContains("(expanded draft -- mock)"), "Continue: the action goes on")
        XCTAssertEqual(aiSent, 1)

        app.buttons["style.ai.clean"].tap()
        XCTAssertFalse(sheet.waitForExistence(timeout: 2), "never asked again")
        XCTAssertEqual(aiSent, 2, "Clean went out without asking")

        // Kept across a relaunch.
        app.terminate()
        launch(asking: true, keep: true)
        startWriting("tea")
        app.openTextRow("style.ai")
        app.buttons["style.ai.expand"].tap()
        XCTAssertTrue(fieldValueContains("(expanded draft -- mock)"))
        XCTAssertFalse(sheet.exists)
    }

    /// #205 F6B: Go in the chat box while writing asks first, as the Polish
    /// row does: Not now sends nothing and says why; Continue rewrites.
    func testGoInTheChatBoxAsksFirst() {
        launch(asking: true)
        startWriting("noodle shop")
        let ask = app.descendants(matching: .any)["writing.ask"]
        ask.tap()
        ask.typeText("make it warmer")
        app.buttons["writing.send"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Go asks first")

        app.buttons["aiConsent.notNow"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(consentLine.waitForExistence(timeout: 3), "the caption says why")
        XCTAssertEqual(aiSent, 0, "Not now: nothing was sent")
        XCTAssertFalse(fieldValueContains("(rewritten -- mock)", timeout: 1))

        app.buttons["writing.send"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.buttons["aiConsent.continue"].tap()
        XCTAssertTrue(fieldValueContains("(rewritten -- mock) noodle shop"), "Continue: the block is rewritten")
        XCTAssertEqual(aiSent, 1)
    }

    /// #206: a page's star is made on the phone, so a Save before consent
    /// neither asks nor sends.
    func testASaveNeitherAsksNorSends() {
        launch(asking: true)
        savePage("A happy picnic")
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "a Save does not ask")
        openJar()
        XCTAssertTrue(app.buttons["jar.star.A happy picnic"].waitForExistence(timeout: 5))
        XCTAssertEqual(aiSent, 0, "nothing was sent")
    }

    func testDictationAsksBeforeTheMicStarts() {
        launch(asking: true)
        startWriting("note")
        let mic = app.buttons["style.mic"]
        mic.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "asked before recording")
        XCTAssertEqual(probeMax("micLive"), 0, "no mic while the sheet is up")
        app.buttons["aiConsent.notNow"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(consentLine.waitForExistence(timeout: 3), "the strip says why")
        XCTAssertEqual(probeMax("micLive"), 0, "Not now: the mic never started")
        XCTAssertTrue(app.micAtRest("style.mic", timeout: 3), "Not now: no take")

        mic.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.buttons["aiConsent.continue"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        // Continue: the tapped take goes on listening.
        XCTAssertTrue(app.micListening("style.mic").waitForExistence(timeout: 5))
        app.cancelTake("style.mic")
        XCTAssertTrue(app.micAtRest("style.mic", timeout: 3))
        // Granted: the next tap records, without asking.
        mic.tap()
        XCTAssertTrue(app.micListening("style.mic").waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.exists, "asked once")
    }

    func testNotNowOnAStickerSaysWhy() {
        launch(asking: true)
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.sticker"].waitForExistence(timeout: 5))
        app.buttons["mode.sticker"].tap()
        let prompt = app.textFields["sticker.prompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.tap()
        prompt.typeText("a cat")
        app.buttons["sticker.generate.run"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.buttons["aiConsent.notNow"].tap()
        XCTAssertTrue(consentLine.waitForExistence(timeout: 5), "the panel says why")
        XCTAssertEqual(aiSent, 0)
    }

    /// #205 R5A: Apply's painting asks first; Not now paints nothing, and
    /// the caption over the Background row says why.
    func testNotNowOnAPaintingSaysWhyOverTheRow() {
        launch(asking: true)
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.background"].waitForExistence(timeout: 5))
        app.openBackground()
        let words = app.textFields["background.apply.input"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        words.typeText("a soft sunset glow")
        app.buttons["background.apply"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.buttons["aiConsent.notNow"].tap()
        let notice = app.staticTexts["background.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "the row says why")
        XCTAssertTrue(notice.label.contains("needs your OK"), notice.label)
        XCTAssertEqual(app.buttons["background.apply"].label, "Apply")
        XCTAssertEqual(words.value as? String, "a soft sunset glow", "the words are back")
        XCTAssertEqual(aiSent, 0)
    }

    func testWithdrawShowsTheSheetAgain() {
        launch(asking: false)
        openSettings()
        let withdraw = app.buttons["settings.aiWithdraw"]
        XCTAssertTrue(withdraw.waitForExistence(timeout: 5))
        withdraw.tap()
        XCTAssertTrue(app.buttons["settings.aiAllow"].waitForExistence(timeout: 5))
        backHome()

        startWriting("noodle shop")
        app.openTextRow("style.ai")
        app.buttons["style.ai.expand"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "withdrawn: the next AI action asks again")
        app.buttons["aiConsent.notNow"].tap()
        XCTAssertFalse(fieldValueContains("(expanded draft -- mock)", timeout: 2))
        XCTAssertEqual(aiSent, 0)
    }
}
