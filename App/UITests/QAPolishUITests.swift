import XCTest

/// The 2026-12-01 QA pass's polish findings (#267): the PLUS card's width
/// (QA 6), the quick-start chips' hit areas (QA 12), VoiceOver labels
/// (QA 9) and the Home chat's failed reply (QA 10).
final class QAPolishUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITEST"]
        app.launch()
        XCTAssertTrue(app.buttons["Start a memory"].waitForExistence(timeout: 8))
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private func homeState() -> [String: Any] {
        let probes = app.descendants(matching: .any).matching(identifier: "debug.state").allElementsBoundByIndex
        for probe in probes {
            guard let data = probe.label.data(using: .utf8),
                  let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  state["scene"] as? String == "home" else { continue }
            return state
        }
        return [:]
    }

    // MARK: QA 6

    func testThePlusCardSpansTheWidth() {
        app.buttons["home.settings"].tap()
        let card = app.descendants(matching: .any)["settings.plusCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        // Settings' cards sit 24 pt in from either side.
        let width = app.windows.firstMatch.frame.width - 2 * 24
        XCTAssertEqual(card.frame.width, width, accuracy: 1, "the PLUS card is \(card.frame.width) pt wide")
    }

    /// The ACCOUNT card above it too, signed in and signed out, and at the
    /// largest text size: it was as wide as its longest wrapped note line.
    func testTheAccountCardSpansTheWidth() {
        let width = app.windows.firstMatch.frame.width - 2 * 24
        let card = app.descendants(matching: .any)["settings.accountCard"]
        for state in ["signed in", "signed out"] {
            if state == "signed out" {
                app.terminate()
                app.launchArguments = ["-UITEST", "-SIGN-IN-ASK"]
                app.launch()
            }
            XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 8))
            app.buttons["home.settings"].tap()
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            XCTAssertEqual(card.frame.width, width, accuracy: 1,
                           "\(state): the ACCOUNT card is \(card.frame.width) pt wide")
        }
        // 125%, the largest step: a tap just past the rail's end.
        let slider = app.otherElements["settings.textSize"]
        let rail = slider.frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: rail.maxX - 37 + 4, dy: rail.maxY - 36)).tap()
        XCTAssertEqual(slider.value as? String, "125 percent")
        XCTAssertEqual(card.frame.width, width, accuracy: 1, "at 125%: the ACCOUNT card is \(card.frame.width) pt wide")
    }

    // MARK: QA 12

    func testQuickStartHitAreasDoNotOverlap() {
        XCTAssertTrue(app.homeAsk.waitForExistence(timeout: 8))
        app.homeAsk.tap()
        let top = app.buttons["chat.quick.Make a healing page"]
        let bottom = app.buttons["chat.quick.Rewrite softer"]
        XCTAssertTrue(top.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(top.frame.maxY, bottom.frame.minY,
                                 "the rows' hit areas overlap: \(top.frame) over \(bottom.frame)")
        XCTAssertLessThanOrEqual(app.buttons["chat.quick.Use my photos"].frame.maxY,
                                 app.buttons["chat.quick.Build a layout"].frame.minY)
    }

    /// Each chip still taps as Apple's 44 pt minimum: what it may not take
    /// toward the other row, it takes away from it.
    func testQuickStartChipsAre44PointsToTheFinger() {
        XCTAssertTrue(app.homeAsk.waitForExistence(timeout: 8))
        app.homeAsk.tap()
        let top = app.buttons["chat.quick.Make a healing page"]
        XCTAssertTrue(top.waitForExistence(timeout: 5))
        for chip in ["Make a healing page", "Use my photos", "Rewrite softer", "Build a layout"] {
            let frame = app.buttons["chat.quick.\(chip)"].frame
            XCTAssertGreaterThanOrEqual(frame.height, 44, "\(chip) is \(frame.height) pt to the finger")
        }
        // The frame is the hit area: a tap 1 pt inside its far edge sends.
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: top.frame.midX, dy: top.frame.minY + 1)).tap()
        let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "reply for UI tests"))
        XCTAssertTrue(reply.firstMatch.waitForExistence(timeout: 5), "the chip's far edge sends it")
    }

    // MARK: QA 9

    func testRestoreSaysWhichPage() {
        app.buttons["collection.Daily Log"].tap()
        let cover = app.buttons["note.Lunch by the river"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        cover.press(forDuration: 0.9)
        app.buttons["Delete"].tap()
        app.buttons["Home"].tap()
        let bin = app.buttons["home.trash"]
        XCTAssertTrue(bin.waitForExistence(timeout: 5))
        bin.tap()
        let restore = app.buttons["trash.restore.Lunch by the river"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        XCTAssertEqual(restore.label, "Restore Lunch by the river")
    }

    func testACanvasPhotoHasALabel() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.image"].waitForExistence(timeout: 5))
        app.buttons["mode.image"].tap()
        let samples = app.buttons["image.library.samples"]
        XCTAssertTrue(samples.waitForExistence(timeout: 5))
        samples.tap()
        let photo = app.descendants(matching: .any).matching(identifier: "element.image").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(photo.label, "Photo")
    }

    func testEveryBackgroundSetHasItsOwnLabel() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.openBackgroundRow("sets")
        let sets = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'background.set.'"))
            .allElementsBoundByIndex
        XCTAssertEqual(sets.count, 8, "the eight sets")
        let labels = sets.map(\.label)
        XCTAssertEqual(Set(labels).count, labels.count, "two sets share a label: \(labels)")
        for label in labels {
            let parts = label.components(separatedBy: ", ")
            XCTAssertEqual(Set(parts).count, parts.count, "a name said twice: \(label)")
        }
    }

    func testAChatPageSaysItsDateOnce() {
        app.askFromHome("noodle shop")
        let hit = app.buttons["chat.hit.Lunch by the river"]
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        // The title and the date, once: the cover's words carried the date
        // and the caption under it said it again.
        let parts = hit.label.components(separatedBy: ", ")
        XCTAssertEqual(parts.count, 2, "\(hit.label)")
        XCTAssertEqual(parts.first, "Lunch by the river")
    }

    func testTheStarJarSaysItsCount() {
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 5))
        let stars = homeState()["headerStars"] as? Int ?? -1
        XCTAssertGreaterThan(stars, 1, "the seed has stars this month")
        XCTAssertEqual(jar.label, "Star jar, \(stars) stars")
    }

    // MARK: QA 10

    /// Try again taps as Apple's 44 pt minimum, though its pill is 28 pt:
    /// a tap 1 pt inside the top of its area sends the message again.
    func testTryAgainIs44PointsToTheFinger() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-CHAT_DELAY", "4000"]
        app.launch()
        app.askFromHome("this should fail")
        let retry = app.buttons["chat.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 12))
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44, "Try again is \(retry.frame.height) pt to the finger")
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: retry.frame.midX, dy: retry.frame.minY + 1)).tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 3), "the top of its area sends the message again")
    }

    /// The mock takes 4 s, so the failed turn is seen to go while the
    /// message goes out again: counting the turns afterwards alone would
    /// also pass if Try again sent nothing.
    func testAFailedReplySaysOfflineAndOffersRetry() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-CHAT_DELAY", "4000"]
        app.launch()
        app.askFromHome("this should fail")
        let line = "You're offline. Check your connection and try again."
        let offline = app.staticTexts[line]
        XCTAssertTrue(offline.waitForExistence(timeout: 12), "the reply says the phone is offline")
        let retry = app.buttons["chat.retry"]
        XCTAssertTrue(retry.exists, "a failed reply offers Try again")
        retry.tap()
        XCTAssertTrue(offline.waitForNonExistence(timeout: 3), "the failed reply goes while the message is resent")
        XCTAssertFalse(retry.exists, "no Try again while it is on its way")
        // The mock fails again: the same message went out once more, in the
        // failed one's place, not as a second copy.
        XCTAssertTrue(retry.waitForExistence(timeout: 12), "the mock fails again")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", line)).count, 1, "one failure reply")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "this should fail")).count, 1,
                       "one copy of the message")
    }
}
