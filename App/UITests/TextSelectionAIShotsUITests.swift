import XCTest

/// Photographs text AI on selected words (#238) in English and Simplified
/// Chinese: the chat box's caption naming the selected words, a Clean up of
/// selected words previewed in place, and Expand's sentence inserted after
/// the sentence where the selection ends, each with the new words selected.
/// The photos ride along as attachments; with SHOTS_DIR set
/// (TEST_RUNNER_SHOTS_DIR for xcodebuild) they are also written there.
final class TextSelectionAIShotsUITests: TextSelectionAITestCase {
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

    private func walkThrough(suffix: String) {
        // A Clean up of "lights", previewed in place with the new words selected.
        writeBlock(walk)
        select("lights", in: walk)
        openPolishRow()
        chip("clean").tap()
        let cleaned = "we walked until the (cleaned -- mock) lights came on"
        XCTAssertTrue(waitForField("==", cleaned), fieldValue())
        XCTAssertTrue(waitForSelection(range(of: "(cleaned -- mock) lights", in: cleaned)))
        shot("238-clean-up-preview-\(suffix)")

        // Back to the text row (the version is kept), "walked" selected,
        // then the caret in the chat box: the caption names the words.
        app.buttons["text.row.back"].tap()
        XCTAssertTrue(app.buttons["keyboard.done"].waitForExistence(timeout: 5))
        select("walked", in: cleaned)
        ask.tap()
        XCTAssertTrue(waitForCaret(in: ask))
        let caption = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "\u{201C}walked\u{201D}"))
        XCTAssertTrue(caption.firstMatch.waitForExistence(timeout: 3), "the caption names the words")
        shot("238-chat-box-caption-\(suffix)")

        // A new block: Expand with "Mei" selected inserts after its sentence.
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        writeBlock(lunch)
        select("Mei", in: lunch)
        openPolishRow()
        chip("expand").tap()
        let expanded = "Lunch with Mei by the river. Added by Mira. The ducks were loud."
        XCTAssertTrue(waitForField("==", expanded), fieldValue())
        XCTAssertTrue(waitForSelection(range(of: "Added by Mira.", in: expanded)))
        shot("238-expand-insert-preview-\(suffix)")
    }

    func testEnglish() {
        walkThrough(suffix: "en")
    }

    func testChinese() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        walkThrough(suffix: "zh")
    }
}
