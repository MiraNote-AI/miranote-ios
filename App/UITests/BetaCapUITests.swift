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

    /// The zh-Hans resend sentence: tap (qing dian, as every tap in the
    /// app) the mic to send this recording again.
    private static let chineseResend = "\u{8F7B}\u{70B9}\u{9EA6}\u{514B}\u{98CE}\u{5373}\u{53EF}"
        + "\u{91CD}\u{65B0}\u{53D1}\u{9001}\u{8FD9}\u{6BB5}\u{5F55}\u{97F3}"

    private func walk(language: String?, suffix: String, caption: String, extra: [String] = []) {
        app.launchArguments = ["-UITEST", "-CAP_FIRST_TAKE"] + extra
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
        // The reason, then how to send the recording again.
        let resend = language == "zh-Hans" ? Self.chineseResend : "Tap the mic to send this recording again."
        let shown = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", caption, resend)
        )
        XCTAssertTrue(shown.firstMatch.waitForExistence(timeout: 8), "the beta cap caption shows")
        XCTAssertFalse(app.staticTexts["paywall.title"].exists, "no paywall")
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
        expand(language: "zh-Hans", suffix: "zh", caption: "\u{5171}\u{4EAB}\u{989D}\u{5EA6}")
    }

    /// The capped take's caption goes when the writing ends: edit the block
    /// again and the mic records anew (it listens), it does not send the
    /// old take.
    func testAHeldBlockTakeEndsWithTheWriting() {
        app.launchArguments = ["-UITEST", "-CAP_FIRST_TAKE"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.take("block.mic")
        let caption = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "shared allowance"))
        XCTAssertTrue(caption.firstMatch.waitForExistence(timeout: 8), "the beta cap caption shows")
        app.buttons["keyboard.done"].tap()
        app.staticTexts["Lunch"].firstMatch.doubleTap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the block is being written again")
        XCTAssertFalse(caption.firstMatch.exists, "the old caption is gone")
        app.startTake("block.mic")
    }

    /// The same in the Mira chat: closed and opened again, the notice is
    /// gone and the mic records anew.
    func testAHeldMiraTakeEndsWithTheChat() {
        app.launchArguments = ["-UITEST", "-CAP_FIRST_TAKE"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        app.openMiraChat()
        app.take("mira.dictation")
        let caption = app.staticTexts["mira.caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 8), "the beta cap notice shows")
        app.buttons["Done"].tap()
        app.openMiraChat()
        XCTAssertFalse(app.staticTexts["mira.caption"].exists, "the old notice is gone")
        app.startTake("mira.dictation")
    }

    /// Typing ends a held take too: the caption goes and the mic records
    /// anew; it does not land the old take after the typed words. In the
    /// block, in the writing's box (its own mic's take) and in Mira's box.
    func testTypingEndsAHeldTake() {
        for (mic, box) in [("block.mic", "canvas.textEditor"), ("style.mic", "writing.ask")] {
            app.launchArguments = ["-UITEST", "-CAP_FIRST_TAKE"]
            app.launch()
            XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
            app.buttons["Start a memory"].tap()
            XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
            app.buttons["mode.text"].tap()
            let field = app.descendants(matching: .any)["canvas.textEditor"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText("Lunch")
            app.take(mic)
            let caption = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "shared allowance"))
            XCTAssertTrue(caption.firstMatch.waitForExistence(timeout: 8), "\(mic): the beta cap caption shows")
            let typed = app.descendants(matching: .any)[box]
            typed.tap()
            typed.typeText(" at noon")
            XCTAssertTrue(caption.firstMatch.waitForNonExistence(timeout: 3), "\(mic): typing took the caption down")
            app.startTake(mic)
        }
        app.launchArguments = ["-UITEST", "-CAP_FIRST_TAKE"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        app.openMiraChat()
        app.take("mira.dictation")
        XCTAssertTrue(app.staticTexts["mira.caption"].waitForExistence(timeout: 8), "the beta cap notice shows")
        app.miraInput.tap()
        app.miraInput.typeText("what about")
        XCTAssertTrue(app.staticTexts["mira.caption"].waitForNonExistence(timeout: 3), "typing took the notice down")
        app.startTake("mira.dictation")
    }

    func testEnglish() {
        walk(language: nil, suffix: "en", caption: "shared allowance")
    }

    /// The whole caption shows at the largest standard text size too.
    func testEnglishAtTheLargestStandardTextSize() {
        walk(language: nil, suffix: "en-xxxl", caption: "shared allowance",
             extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
    }

    func testSimplifiedChinese() {
        walk(language: "zh-Hans", suffix: "zh", caption: "\u{5171}\u{4EAB}\u{989D}\u{5EA6}")
    }

    /// A kept take's caption shows whole, the resend sentence too, where it
    /// needs three lines: the beta cap at the app's largest text size (the
    /// app's own setting, which the caption follows; iOS's does not move it).
    /// Two lines tall, the caption cut "Tap the mic to send..." off.
    func testAKeptTakeCaptionThatNeedsThreeLinesShowsWhole() {
        launchAtTheLargestAppTextSize()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lunch")
        app.take("block.mic")
        assertShowsWhole("shared allowance", lines: 3, scale: 1.25)
    }

    /// The same over the Mira chat's box.
    func testAKeptMiraTakeCaptionThatNeedsThreeLinesShowsWhole() {
        launchAtTheLargestAppTextSize()
        app.openMiraChat()
        app.take("mira.dictation")
        assertShowsWhole("shared allowance", lines: 3, scale: 1.25)
    }

    private func launchAtTheLargestAppTextSize() {
        app.launchArguments = ["-UITEST", "-CAP_FIRST_TAKE", "-miranote.settings.textScale", "<real>1.25</real>"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
    }

    /// The caption (13 pt at the app's text scale, a line as tall as its
    /// size) is at least `lines` lines tall.
    private func assertShowsWhole(
        _ caption: String, lines: Int, scale: CGFloat, file: StaticString = #filePath, line: UInt = #line
    ) {
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", caption)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 8), "the caption shows", file: file, line: line)
        let lineHeight = 13 * scale
        XCTAssertGreaterThan(text.frame.height, (CGFloat(lines) - 0.5) * lineHeight,
                             "cut: \(text.frame.height) pt tall for \(lines) lines of \(lineHeight) pt",
                             file: file, line: line)
    }
}
