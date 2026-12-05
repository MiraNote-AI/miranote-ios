import XCTest

/// Handoff screens 08 and 22: the live recording bar can throw the take
/// away, and an element dropped below the canvas is deleted (one tap from
/// undone).
final class RecorderAndDeleteUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITEST"]
        app.launch()
        app.buttons["Start a memory"].tap()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testDiscardThrowsTheTakeAway() {
        XCTAssertTrue(app.buttons["mode.voice"].waitForExistence(timeout: 5))
        app.buttons["mode.voice"].tap()
        app.buttons["recorder.record"].tap()
        let discard = app.buttons["recorder.discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["recorder.stop"].exists)
        // Stop is the only way to end a live take: 44 x 44 to the finger.
        for control in [discard, app.buttons["recorder.stop"]] {
            XCTAssertGreaterThanOrEqual(control.frame.width, 44)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        }

        discard.tap()
        let stop = app.buttons["recorder.stop"]
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: stop)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["recorder.record"].exists, "back to the dock, not re-armed")
        XCTAssertFalse(app.buttons["recorder.keep"].exists, "no result sheet: the take is gone")
        XCTAssertFalse(app.staticTexts["tap to play"].exists, "and no marker was placed")
        XCTAssertFalse(pendingMarker.exists, "nor is one still pulsing")
    }

    // Screen 08: while recording, a marker pulses where the take will
    // land; the live bar shows the clock.
    func testRecordingShowsWhereTheTakeWillLand() {
        startRecording()
        XCTAssertTrue(pendingMarker.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "voice recording"
        shot.lifetime = .keepAlways
        add(shot)
    }

    // Screen 09: Stop attaches the take at once; Revert takes it off the
    // page again and Voice records a new one -- re-record is Revert + Voice.
    func testRevertTakesTheAttachedSoundOffAndVoiceRecordsAgain() {
        startRecording()
        let pendingFrame = pendingMarker.frame
        app.buttons["recorder.stop"].tap()

        let revert = app.buttons["recorder.revert"]
        XCTAssertTrue(revert.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sound is attached."].exists)
        XCTAssertLessThan(app.buttons["recorder.keep"].frame.maxY, app.buttons["mode.voice"].frame.minY,
                          "the sheet floats above the tool bar, which stays usable")
        let marker = app.staticTexts["tap to play"]
        XCTAssertTrue(marker.exists, "attached before any choice")
        XCTAssertEqual(app.buttons["sound.play"].frame.midX, pendingFrame.midX, accuracy: 2,
                       "the take lands where its marker pulsed")
        XCTAssertEqual(app.buttons["sound.play"].frame.midY, pendingFrame.midY, accuracy: 2)
        XCTAssertEqual(app.miraComposer.label, "Ask Mira to adjust sound...",
                       "the composer speaks of sound")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "sound attached"
        shot.lifetime = .keepAlways
        add(shot)

        revert.tap()
        waitGone(marker)
        XCTAssertFalse(app.buttons["recorder.keep"].exists, "the sheet leaves with the take")
        XCTAssertFalse(app.buttons["editor.undo"].isEnabled, "nothing left to undo on a fresh page")

        app.buttons["mode.voice"].tap()
        XCTAssertTrue(app.buttons["recorder.record"].waitForExistence(timeout: 5), "Voice records again")
    }

    // Any other change while the sheet shows makes Revert dishonest: the
    // sheet steps aside and the take stays.
    func testAnotherEditKeepsTheAttachedSound() {
        startRecording()
        app.buttons["recorder.stop"].tap()
        XCTAssertTrue(app.buttons["recorder.revert"].waitForExistence(timeout: 5))
        addTextBlock("after the take")
        XCTAssertFalse(app.buttons["recorder.revert"].exists)
        XCTAssertTrue(app.staticTexts["tap to play"].exists)
    }

    // QA 2026-12-01 #2: leaving the app ends a live recording as Stop
    // does, as text and Mira dictation end theirs (#150): what it captured
    // is on the page, and no mic is left on.
    func testLeavingTheAppEndsARecordingAndKeepsIt() {
        startRecording()
        sleep(1)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        assertTheTakeWasKept()
    }

    // A call or Siri interrupting the audio (#218) ends it the same way.
    func testAnAudioInterruptionEndsARecordingAndKeepsIt() {
        app.terminate()
        app.launchArguments += ["-AUDIO_INTERRUPT_AFTER", "1500"]
        app.launch()
        app.buttons["Start a memory"].tap()
        startRecording()
        assertTheTakeWasKept()
    }

    // Leaving the app files the take with the page (#268); Revert back in
    // the app empties the canvas, and Home then files nothing (#282).
    func testARevertedTakeLeavesNoAutosavedPage() {
        startRecording()
        sleep(1)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        assertTheTakeWasKept()
        app.buttons["recorder.revert"].tap()
        XCTAssertTrue(app.buttons["mode.voice"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["tap to play"].exists, "Revert took the clip off the canvas")

        app.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
        app.buttons["collection.Daily Log"].tap()
        let filed = NSPredicate(format: "identifier BEGINSWITH 'note.' AND identifier != 'note.add'")
        let covers = app.buttons.matching(filed)
        XCTAssertTrue(covers.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(covers.count, 2, "Daily Log stays at its seeded 2 notes")
    }

    // Kept on return instead, the take leaves the page the autosave
    // filed: only a canvas left blank takes the autosave back (#282).
    func testAKeptTakeKeepsItsAutosavedPage() {
        startRecording()
        sleep(1)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        assertTheTakeWasKept()
        app.buttons["recorder.keep"].tap()

        app.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 5))
        app.buttons["collection.Daily Log"].tap()
        let filed = NSPredicate(format: "identifier BEGINSWITH 'note.' AND identifier != 'note.add'")
        let covers = app.buttons.matching(filed)
        XCTAssertTrue(covers.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(covers.count, 3, "the take's page joins the seeded 2 notes")
        XCTAssertTrue(app.buttons["note.New memory"].exists)
    }

    private func assertTheTakeWasKept(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["recorder.keep"].waitForExistence(timeout: 5), "the take was not ended",
                      file: file, line: line)
        XCTAssertFalse(app.buttons["recorder.stop"].exists, "still recording", file: file, line: line)
        XCTAssertTrue(app.staticTexts["tap to play"].exists, "the take is on the page", file: file, line: line)
        let probe = app.descendants(matching: .any).matching(identifier: "debug.state").firstMatch
        XCTAssertTrue(probe.label.contains("\"micLive\":0"), "the mic stayed on: \(probe.label)",
                      file: file, line: line)
    }

    private var pendingMarker: XCUIElement {
        app.descendants(matching: .any)["recorder.pendingMarker"]
    }

    private func startRecording() {
        XCTAssertTrue(app.buttons["mode.voice"].waitForExistence(timeout: 5))
        app.buttons["mode.voice"].tap()
        app.buttons["recorder.record"].tap()
        XCTAssertTrue(app.buttons["recorder.stop"].waitForExistence(timeout: 5))
    }

    private func waitGone(_ element: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed)
    }

    func testDroppingBelowTheCanvasDeletesThenUndoRestores() {
        addTextBlock("drop me in the bin")
        let title = app.staticTexts["drop me in the bin"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))

        // The tool bar sits below the canvas: the delete zone.
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let bin = app.buttons["mode.voice"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.08, thenDragTo: bin)

        let undo = app.buttons["toast.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(title.exists)
        XCTAssertFalse(app.descendants(matching: .any)["canvas.deleteZone"].exists, "the zone leaves with the drag")

        undo.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
    }

    private func addTextBlock(_ text: String) {
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text)
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }
}
