import XCTest

/// A beta cap's 429 on a take (#311): the caption says the beta's shared
/// allowance is used up and the take is kept, so the next tap of the mic
/// sends it again without speaking. With SHOTS_DIR set the screen is also
/// written there, in English and Simplified Chinese.
final class BetaCapUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? screenshot.pngRepresentation.write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            )
        }
    }

    private func walk(language: String?, suffix: String, caption: String) {
        app.launchArguments = ["-UITEST", "-CAP_FIRST_TAKE"]
            + (language.map { ["-AppleLanguages", "(\($0))"] } ?? [])
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.take("block.mic")
        let shown = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", caption))
        XCTAssertTrue(shown.firstMatch.waitForExistence(timeout: 8), "the beta cap caption shows")
        XCTAssertFalse(app.staticTexts["Plus"].exists, "no paywall")
        shot("beta-cap-dictation-\(suffix)")
        app.buttons["block.mic"].tap()
        let landed = NSPredicate(format: "value == %@", "Lunch Transcribed voice note (mock)")
        let inField = XCTNSPredicateExpectation(predicate: landed, object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [inField], timeout: 8), .completed,
                       "the kept take was not sent again: \(field.value ?? "")")
    }

    /// Expand on a text whose 429 names the beta plan: the caption says so,
    /// and no paywall opens.
    private func expand(language: String?, suffix: String, caption: String) {
        app.launchArguments = ["-UITEST", "-AI-LIMIT-REACHED", "-AI-LIMIT-BETA"]
            + (language.map { ["-AppleLanguages", "(\($0))"] } ?? [])
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("noodle shop")
        if !app.buttons["style.ai.expand"].exists { app.openTextRow("style.ai") }
        app.buttons["style.ai.expand"].tap()
        let shown = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", caption))
        XCTAssertTrue(shown.firstMatch.waitForExistence(timeout: 8), "the beta cap caption shows")
        XCTAssertFalse(app.staticTexts["paywall.title"].waitForExistence(timeout: 2), "no paywall")
        shot("beta-cap-expand-\(suffix)")
    }

    func testExpandEnglish() {
        expand(language: nil, suffix: "en", caption: "shared allowance")
    }

    func testExpandSimplifiedChinese() {
        expand(language: "zh-Hans", suffix: "zh", caption: "共享额度")
    }

    func testEnglish() {
        walk(language: nil, suffix: "en", caption: "shared allowance")
    }

    func testSimplifiedChinese() {
        walk(language: "zh-Hans", suffix: "zh", caption: "共享额度")
    }
}
