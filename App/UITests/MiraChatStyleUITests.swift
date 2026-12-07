import XCTest

/// Handoff screen 02 with the shared Mira composer (team lead, 2026-12-02):
/// "+" on the left, the field, the mic, and the round Send beside it once
/// there is something to send. Return sends. Leaves by the Home pill.
final class MiraChatStyleUITests: XCTestCase {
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

    private func openChat() {
        app.askFromHome("say hello")
        XCTAssertTrue(app.buttons["chat.plus"].waitForExistence(timeout: 5))
    }

    private var field: XCUIElement { app.descendants(matching: .any)["chat.field"] }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testChatSendsWithThePillAndLeavesByHome() {
        openChat()
        XCTAssertTrue(app.staticTexts["Ask Mira anything..."].exists)
        XCTAssertFalse(app.buttons["chat.send"].exists, "an empty draft offers +, not Send")
        attach("chat-empty")

        field.tap()
        field.typeText("one more thing")
        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertEqual(send.label, "Send")
        // Owner decision: "+" stays beside Send, so photos can follow words
        // (this used to assert that "+" became Send).
        XCTAssertTrue(app.buttons["chat.plus"].exists, "+ stays beside Send")
        attach("chat-typing")
        send.tap()
        XCTAssertTrue(app.staticTexts["one more thing"].waitForExistence(timeout: 5))
        XCTAssertTrue(send.waitForNonExistence(timeout: 5), "nothing left to send")

        app.buttons["chat.home"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
    }

    /// The app leaving mid-take stops the mic: nothing is kept, and the
    /// mic talks again on return.
    func testLeavingTheAppMidTakeLeavesNoMicOn() {
        openChat()
        app.buttons["chat.mic"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat.voice.recording"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.buttons["chat.mic"].waitForExistence(timeout: 5), "the mic stayed live behind the app")
        sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["chat.voice.recording"].exists)
        XCTAssertFalse((field.value as? String ?? "").contains("Transcribed"), "nothing of the take is kept")
    }

    /// A call or Siri interrupts the audio while the Home chat's take
    /// listens (#218): the take stops with nothing kept, as leaving the app
    /// does, and the mic does not come back on.
    func testAnAudioInterruptionStopsTheTakeWithNothingKept() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-AUDIO_INTERRUPT_AFTER", "1500"]
        app.launch()
        openChat()
        app.buttons["chat.mic"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat.voice.recording"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat.mic"].waitForExistence(timeout: 8), "the mic stayed on")
        XCTAssertFalse(app.descendants(matching: .any)["chat.voice.recording"].exists)
        XCTAssertFalse((field.value as? String ?? "").contains("Transcribed"), "nothing of the take is kept")
    }

    // Voice-to-text (Q1A): tap the mic, then the check. "Writing it down..."
    // holds Send and the mic; the words land after the typed ones for
    // editing; nothing is sent. The mic stays beside Send (Q2A), so a
    // second take adds to the first.
    func testTapToDictateFillsTheFieldAndWaitsForSend() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-TRANSCRIBE_DELAY", "1500"]
        app.launch()
        openChat()
        XCTAssertFalse(app.buttons["chat.send"].exists, "no words, no Send")
        XCTAssertEqual(app.buttons["chat.mic"].label, "Dictate")
        field.tap()
        field.typeText("Lunch")
        XCTAssertTrue(app.buttons["chat.send"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat.mic"].exists, "the mic stays beside Send")

        app.buttons["chat.mic"].tap()
        let listening = app.descendants(matching: .any)["chat.voice.recording"]
        XCTAssertTrue(listening.waitForExistence(timeout: 5))
        XCTAssertEqual(listening.label, "Listening, double-tap to finish")
        XCTAssertEqual(app.buttons["chat.voice.cancel"].label, "Cancel dictation")
        XCTAssertFalse(app.buttons["chat.plus"].exists, "x takes the + place while listening")
        attach("chat-voice-listening")
        app.buttons["chat.voice.finish"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["chat.voice.writingDown"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["chat.send"].isEnabled, "Send waits for the words")
        XCTAssertFalse(app.buttons["chat.mic"].isEnabled)
        attach("chat-voice-writing-down")

        let landed = NSPredicate(format: "value == %@", "Lunch Transcribed voice note (mock)")
        expectation(for: landed, evaluatedWith: field)
        waitForExpectations(timeout: 6)
        XCTAssertTrue(app.buttons["chat.send"].isEnabled)
        XCTAssertFalse(app.staticTexts["Transcribed voice note (mock)"].exists, "not sent as a bubble")
        attach("chat-voice-filled")

        app.buttons["chat.mic"].tap()
        XCTAssertTrue(listening.waitForExistence(timeout: 5))
        // The keyboard the first take brought up is still going down: a tap
        // on the moving composer misses.
        let finish = app.buttons["chat.voice.finish"]
        waitUntilStill(finish)
        finish.tap()
        let twice = NSPredicate(
            format: "value == %@", "Lunch Transcribed voice note (mock) Transcribed voice note (mock)"
        )
        let both = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: twice, object: field)], timeout: 6)
        XCTAssertEqual(both, .completed,
                       "the second take lands after the first: \(field.value ?? ""), listening: \(listening.exists)")
    }

    /// Until `element` stops moving (the keyboard carries the composer).
    private func waitUntilStill(_ element: XCUIElement) {
        var last = element.frame
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = element.frame
            if now == last { return }
            last = now
        }
    }

    /// The transcriber unreachable (offline, or a 503): the hint shows over
    /// the composer, nothing lands, and VoiceOver hears the hint on the mic
    /// (#292).
    func testAnUnreachableTranscriberSaysSoOnTheMic() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-FAIL_FIRST_TAKE"]
        app.launch()
        openChat()
        app.buttons["chat.mic"].tap()
        XCTAssertTrue(app.buttons["chat.voice.finish"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["chat.voice.finish"].tap()
        let hint = "Couldn't reach the transcriber -- try again?"
        XCTAssertTrue(app.staticTexts[hint].waitForExistence(timeout: 8), "the hint shows")
        XCTAssertTrue(app.descendants(matching: .any)["chat.hint"].exists, "over the composer")
        XCTAssertEqual(app.buttons["chat.mic"].value as? String, hint, "VoiceOver hears it on the mic")
        XCTAssertFalse((field.value as? String ?? "").contains("Transcribed"), "nothing landed")
    }

    func testCancelKeepsNothing() {
        openChat()
        app.buttons["chat.mic"].tap()
        XCTAssertTrue(app.buttons["chat.voice.cancel"].waitForExistence(timeout: 5))
        app.buttons["chat.voice.cancel"].tap()
        XCTAssertTrue(app.buttons["chat.mic"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(app.staticTexts["Ask Mira anything..."].exists, "a cancelled take leaves the field empty")
        XCTAssertTrue(app.buttons["chat.plus"].exists)
    }

    func testPlusOpensThePhotoTray() {
        openChat()
        app.buttons["chat.plus"].tap()
        XCTAssertTrue(app.buttons["chat.tray.photos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat.tray.camera"].exists)
        attach("chat-tray")

        app.buttons["chat.plus"].tap()
        XCTAssertFalse(app.buttons["chat.tray.photos"].waitForExistence(timeout: 2), "+ again closes it")
    }

    // Under -UITEST, Camera stages a canned photo (the system camera
    // cannot be driven) so the send path can run end to end.
    func testSendingAStagedPhotoShowsItInTheBubble() {
        openChat()
        app.buttons["chat.plus"].tap()
        app.buttons["chat.tray.camera"].tap()

        let staged = app.descendants(matching: .any)["chat.staged.0"]
        XCTAssertTrue(staged.waitForExistence(timeout: 5))
        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.exists, "a photo alone can be sent")
        XCTAssertTrue(send.isEnabled)
        attach("chat-staged")

        field.tap()
        field.typeText("what should I write?")
        send.tap()

        XCTAssertTrue(app.descendants(matching: .any)["chat.message.photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["what should I write?"].exists)
        XCTAssertFalse(staged.exists, "the staged strip empties on send")
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "scripted")
        ).firstMatch.waitForExistence(timeout: 8), "Mira answered")
        attach("chat-photo-sent")
    }

    func testAStagedPhotoCanBeRemoved() {
        openChat()
        app.buttons["chat.plus"].tap()
        app.buttons["chat.tray.camera"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat.staged.0"].waitForExistence(timeout: 5))

        app.buttons["chat.staged.0.remove"].tap()

        XCTAssertFalse(app.descendants(matching: .any)["chat.staged.0"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["chat.send"].waitForNonExistence(timeout: 3), "nothing to send: Send goes")
        XCTAssertTrue(app.buttons["chat.plus"].exists)
    }

    // The keyboard's Send (the Return key) sends a several-word message --
    // typed in one go with its Return.
    func testReturnSendsTheDraft() {
        openChat()
        field.tap()
        field.typeText("hello from return\n")
        XCTAssertTrue(app.staticTexts["hello from return"].waitForExistence(timeout: 5), "sent as a bubble")
        XCTAssertTrue(app.staticTexts["Ask Mira anything..."].waitForExistence(timeout: 5), "and the field is empty")
    }

    // ... and with Return as its own key press after the words.
    func testReturnAsItsOwnKeyPressSendsTheDraft() {
        openChat()
        field.tap()
        field.typeText("hello from return")
        field.typeText("\n")
        XCTAssertTrue(app.staticTexts["hello from return"].waitForExistence(timeout: 5), "sent as a bubble")
    }

    // A paste never sends, even lines that end in a new line.
    func testAPastedMultiLineTextIsNotSent() {
        openChat()
        field.tap()
        app.paste("line one\nline two\n", into: field)
        sleep(2)
        let bubbles = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "line one"))
        XCTAssertEqual(bubbles.count, 0, "nothing was sent")
        XCTAssertTrue((field.value as? String ?? "").contains("line one"), "the words wait in the field")
    }

    // A photo can be added after typing: "+" is still there.
    func testAPhotoCanFollowTheWords() {
        openChat()
        field.tap()
        field.typeText("look at this")
        app.buttons["chat.plus"].tap()
        app.buttons["chat.tray.camera"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat.staged.0"].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "look at this", "the words wait with the photo")
    }
}
