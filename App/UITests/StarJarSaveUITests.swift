import XCTest

/// What a Save does to the star jar (#206): an edited page's star shows
/// its new face at once, a never-saved draft's first Save flies in, and
/// the fold keeps #212's rules (#234): a tap or the app leaving lands the
/// star at once, and under Reduce Motion it fades in.
final class StarJarSaveUITests: XCTestCase {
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

    private func openJar() {
        let entry = app.buttons["home.starJar"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        XCTAssertTrue(app.staticTexts["Star jar"].waitForExistence(timeout: 5))
    }

    /// The element's average color, 0-255 per channel.
    private func averageColor(of element: XCUIElement) -> [Double] {
        guard let image = element.screenshot().image.cgImage else { return [0, 0, 0] }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [0, 0, 0] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sums = [0.0, 0.0, 0.0]
        for index in stride(from: 0, to: pixels.count, by: 4) {
            for channel in 0..<3 { sums[channel] += Double(pixels[index + channel]) }
        }
        return sums.map { $0 / Double(width * height) }
    }

    private func difference(_ lhs: [Double], _ rhs: [Double]) -> Double {
        zip(lhs, rhs).map { abs($0 - $1) }.reduce(0, +)
    }

    /// A seeded page's star is baked when a jar first shows it (Home's,
    /// #243). Held open, painted lilac and saved, it is a new star back in
    /// that same jar -- not only in a jar opened afresh.
    func testAPageEditedFromTheJarShowsItsNewStarThere() {
        openJar()
        let star = app.buttons["jar.star.Slow morning, good coffee"]
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        sleep(3)
        let before = averageColor(of: star)

        star.press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        app.buttons["reading.edit"].tap()
        XCTAssertTrue(app.buttons["mode.background"].waitForExistence(timeout: 5))
        app.openBackgroundRow("color")
        let lilac = app.buttons["background.color.#E6D9F0"]
        XCTAssertTrue(lilac.waitForExistence(timeout: 5))
        lilac.tap()
        app.closeBackground()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 5))
        app.buttons["reading.back"].tap()
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        sleep(2)
        let back = averageColor(of: star)

        app.buttons["Home"].tap()
        openJar()
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        sleep(3)
        let afresh = averageColor(of: star)
        XCTAssertGreaterThan(difference(before, afresh), 15, "lilac paper makes a new star: \(before) -> \(afresh)")
        XCTAssertLessThan(difference(back, afresh), 3, "the jar it was edited from shows it too: \(back) vs \(afresh)")
    }

    /// #205 R5A: Save is greyed while Background is open, so a painting
    /// cannot be saved half way from the header. Closed mid-painting, the
    /// page saves as it shows: one star, and the painting that comes after
    /// the Save never reaches the saved page.
    func testClosingBackgroundMidPaintingThenSaveFilesThePageAsShown() {
        app.terminate()
        app.launchArguments = ["-UITEST", "-GENERATE_DELAY", "4000"]
        app.launch()
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 8))
        XCTAssertEqual(jar.value as? String, "0")
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Lake day")
        app.buttons["keyboard.done"].tap()

        app.openBackground()
        let words = app.textFields["background.apply.input"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        words.typeText("a soft sunset glow")
        app.buttons["background.apply"].tap()
        XCTAssertTrue(app.staticTexts["background.status"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Save"].isEnabled, "Save waits for the tool to close")
        app.buttons["background.back"].tap()
        XCTAssertTrue(app.buttons["mode.background"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save"].isEnabled)
        app.buttons["Save"].tap()

        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: jar)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 6), .completed, "the star lands once")
        // Past the painting's own time.
        sleep(5)
        XCTAssertEqual(jar.value as? String, "1", "and only once")
        openJar()
        let star = app.buttons["jar.star.Lake day"]
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        star.press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["reading.edit"].waitForExistence(timeout: 5))
        app.buttons["reading.edit"].tap()
        XCTAssertTrue(app.buttons["mode.background"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.backdrop, "", "the late painting never reached the saved page: \(app.canvasProbe.label)")
    }

    /// A Mira chat draft has never been saved: its first Save makes it a
    /// star, which flies into the jar circle like a new page's.
    func testAChatDraftsFirstSaveFliesIntoTheJar() {
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 8))
        XCTAssertEqual(jar.value as? String, "0")
        app.askFromHome("draft me a noodle page")
        let card = app.buttons["chat.draft.open"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["Drafted by Mira"].waitForExistence(timeout: 5))

        app.buttons["Save"].tap()
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: jar)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 6), .completed, "the star lands once")
        sleep(2)
        XCTAssertEqual(jar.value as? String, "1", "and only once")
    }

    /// A new page is dated today: its star lands in the header jar, which
    /// VoiceOver hears as ever, once, and no toast names a month (#259
    /// names one only for another month's jar).
    func testASaveThisMonthNamesNoMonth() {
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 8))
        saveNewPage()
        let toast = app.descendants(matching: .any).matching(identifier: "jar.toast").firstMatch
        XCTAssertFalse(toast.waitForExistence(timeout: 5), "no month is named")
        assertLandedOnce(jar, within: 3, "the star lands")
        let announced = homeState["announcements"] as? [String] ?? []
        XCTAssertEqual(announced.filter { $0.localizedCaseInsensitiveContains("star jar") },
                       ["Saved to your star jar"], "the landing as ever: \(announced)")
    }

    /// A draft's first Save from Reading makes it a star with no fold, which
    /// plays only on Home: a toast says so, which VoiceOver hears (#276).
    func testADraftsFirstSaveAwayFromHomeSaysItIsAStar() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("A quiet draft")
        app.buttons["keyboard.done"].tap()
        app.buttons["Home"].tap()
        let draftToast = app.descendants(matching: .any).matching(identifier: "draft.toast").firstMatch
        XCTAssertTrue(draftToast.waitForExistence(timeout: 5))

        app.buttons["collection.Daily Log"].tap()
        let cover = app.buttons["note.A quiet draft"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        cover.tap()
        app.buttons["reading.edit"].tap()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()

        let toast = app.descendants(matching: .any).matching(identifier: "jar.toast").firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "the first Save says the page is a star")
        XCTAssertEqual(toast.label, "Saved to your star jar")
        XCTAssertTrue(app.buttons["reading.back"].exists, "shown over Reading")
        let announced = homeState["announcements"] as? [String] ?? []
        XCTAssertEqual(announced.filter { $0.localizedCaseInsensitiveContains("star jar") },
                       ["Saved to your star jar"], "VoiceOver hears it once: \(announced)")

        // Only the first Save: a saved page already has its star.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: toast)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed)
        app.buttons["reading.edit"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.buttons["reading.back"].waitForExistence(timeout: 5))
        XCTAssertFalse(toast.waitForExistence(timeout: 3), "a saved page's Save says nothing")
    }

    // MARK: The fold's rules

    /// Home's flow as its debug probe reports it.
    private var homeState: [String: Any] {
        let probes = app.descendants(matching: .any).matching(identifier: "debug.state").allElementsBoundByIndex
        for probe in probes {
            guard let data = probe.label.data(using: .utf8),
                  let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  state["scene"] as? String == "home" else { continue }
            return state
        }
        return [:]
    }

    private func relaunch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = ["-UITEST"] + arguments
        app.launch()
    }

    /// A new page of words, saved from the editor.
    private func saveNewPage() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("A happy picnic")
        app.buttons["keyboard.done"].tap()
        app.buttons["Save"].tap()
    }

    private func waitUntil(_ timeout: TimeInterval, _ message: @autoclosure () -> String,
                           _ condition: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: timeout), .completed, message())
    }

    /// The fold is playing: its star is on its way, not in the jar yet.
    private func waitForTheFold(_ jar: XCUIElement) {
        waitUntil(8, "the fold plays: \(homeState)") { self.homeState["starArriving"] as? Bool == true }
        sleep(2)
        XCTAssertEqual(jar.value as? String, "0", "2 s into an 18 s fold, the star is not in yet")
    }

    /// The star is in the jar, once, and nothing is on its way.
    private func assertLandedOnce(_ jar: XCUIElement, within timeout: TimeInterval, _ message: String) {
        waitUntil(timeout, "\(message): \(homeState)") {
            jar.value as? String == "1" && self.homeState["starArriving"] as? Bool == false
        }
        sleep(3)
        XCTAssertEqual(jar.value as? String, "1", "\(message), once")
    }

    /// #212's rule, kept by design X: a tap on Home during the fold lands
    /// the star at once. `-STAR_SLOW 10` makes the fold 18 s long, so the
    /// tap is surely mid-fold and "at once" is well before its end.
    func testATapDuringTheFoldLandsTheStarAtOnce() {
        relaunch(["-STAR_SLOW", "10"])
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 8))
        saveNewPage()
        waitForTheFold(jar)
        // The headline, which no button takes.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap()
        assertLandedOnce(jar, within: 4, "a tap lands it at once")
    }

    /// #212's rule, kept by design X: the app leaving during the fold
    /// lands the star; back on Home it is in, and no fold plays again.
    func testLeavingTheAppDuringTheFoldLandsTheStar() {
        relaunch(["-STAR_SLOW", "10"])
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 8))
        saveNewPage()
        waitForTheFold(jar)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(jar.waitForExistence(timeout: 5))
        assertLandedOnce(jar, within: 4, "back from the background, it is in")
    }

    /// Under Reduce Motion the page cross-fades to its star, which fades
    /// out where it is as it fades into the header jar (0.5 s): the star
    /// lands once, and nothing travels across the screen or changes size
    /// (#243).
    func testUnderReduceMotionASaveFadesItsStarIn() {
        relaunch(["-REDUCE_MOTION"])
        let jar = app.buttons["home.starJar"]
        XCTAssertTrue(jar.waitForExistence(timeout: 8))
        XCTAssertEqual(jar.value as? String, "0")
        saveNewPage()
        assertLandedOnce(jar, within: 5, "the fade lands it")
        let state = homeState
        XCTAssertGreaterThan(state["fadeFrames"] as? Int ?? 0, 1, "the fade drew its star: \(state)")
        XCTAssertEqual(state["fadeTravel"] as? Double ?? .nan, 0, accuracy: 0.5, "it fades where it is: \(state)")
        XCTAssertEqual(state["fadeResize"] as? Double ?? .nan, 0, accuracy: 0.5, "at one size: \(state)")
    }
}

// MARK: A first Save away from Home, dated another month

extension StarJarSaveUITests {
    /// A draft dated last month, saved for the first time from Reading: its
    /// star went into that month's jar, so the toast names that jar, as
    /// Home's does after the fold (#259), and VoiceOver hears it once (#276).
    func testADraftsFirstSaveAwayFromHomeNamesItsMonthsJar() {
        app.buttons["Start a memory"].tap()
        XCTAssertTrue(app.buttons["mode.text"].waitForExistence(timeout: 5))
        app.buttons["mode.text"].tap()
        let field = app.descendants(matching: .any)["canvas.textEditor"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("A dated draft")
        app.buttons["keyboard.done"].tap()
        app.buttons["Home"].tap()
        let draftToast = app.descendants(matching: .any).matching(identifier: "draft.toast").firstMatch
        XCTAssertTrue(draftToast.waitForExistence(timeout: 5))

        app.buttons["collection.Daily Log"].tap()
        let cover = app.buttons["note.A dated draft"]
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        let monthsJar = "Saved to \(monthName(of: redateToLastMonth(cover)))'s star jar"
        cover.tap()
        app.buttons["reading.edit"].tap()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()

        let toast = app.descendants(matching: .any).matching(identifier: "jar.toast").firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "the first Save says where the star went")
        XCTAssertEqual(toast.label, monthsJar, "that month's jar, not the header's")
        XCTAssertTrue(app.buttons["reading.back"].exists, "shown over Reading")
        let announced = homeState["announcements"] as? [String] ?? []
        XCTAssertEqual(announced.filter { $0.localizedCaseInsensitiveContains("star jar") },
                       [monthsJar], "VoiceOver hears it once: \(announced)")
    }

    /// Dates the page under `cover` the 15th of last month, from its
    /// "Change date" sheet; that day.
    private func redateToLastMonth(_ cover: XCUIElement) -> Date {
        cover.press(forDuration: 1.0)
        let change = app.buttons["Change date"]
        XCTAssertTrue(change.waitForExistence(timeout: 5), "the cover's menu")
        change.tap()
        let picker = app.datePickers.firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the date sheet")
        picker.buttons["Previous Month"].tap()
        let fifteenth = picker.buttons.matching(NSPredicate(format: "label ENDSWITH ' 15'")).firstMatch
        XCTAssertTrue(fifteenth.waitForExistence(timeout: 5), "the 15th: \(picker.debugDescription)")
        fifteenth.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "the sheet closes")
        let calendar = Calendar.current
        var day = calendar.dateComponents([.year, .month], from: calendar.date(byAdding: .month, value: -1, to: .now)!)
        day.day = 15
        return calendar.date(from: day)!
    }

    /// `day`'s month as a Save names its jar, in English: "November", or
    /// "December 2025" from another year.
    private func monthName(of day: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        let thisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        formatter.setLocalizedDateFormatFromTemplate(thisYear ? "MMMM" : "MMMMyyyy")
        return formatter.string(from: day)
    }
}
