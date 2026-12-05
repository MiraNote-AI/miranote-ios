import XCTest

/// A push about an earlier month (#259): its page is dated its photos'
/// day, so its star goes into that month's jar, not the header jar's. The
/// fold plays as ever; the save toast says which month's jar has it, and
/// VoiceOver hears that instead of the generic line.
/// `-TRIGGER-DAYS-BACK 30` moves the synthetic photos 30 days further back:
/// group A, the push opened, is then 33 days old, always an earlier month.
extension PhotoTriggerUITests {
    private static let daysBack = 30

    /// What the toast says for group A's month, in English: "Saved to
    /// October's star jar", or "Saved to December 2025's star jar" from
    /// another year.
    private var pastMonthToast: String {
        let day = Calendar.current.date(byAdding: .day, value: -(3 + Self.daysBack), to: .now)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        let thisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        formatter.setLocalizedDateFormatFromTemplate(thisYear ? "MMMM" : "MMMMyyyy")
        return "Saved to \(formatter.string(from: day))'s star jar"
    }

    /// The lines Home's probe says were announced to VoiceOver.
    private var announced: [String] {
        let probes = app.descendants(matching: .any).matching(identifier: "debug.state").allElementsBoundByIndex
        for probe in probes {
            guard let data = probe.label.data(using: .utf8),
                  let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  state["scene"] as? String == "home" else { continue }
            return state["announcements"] as? [String] ?? []
        }
        return []
    }

    /// Saves group A's page, `daysBack` further back, from its canvas.
    private func savePastMonthPush(_ extra: [String] = []) {
        let back = ["-TRIGGER-DAYS-BACK", "\(Self.daysBack)"] + extra
        launch(back)
        pushAndWait()
        openLatestPush(back)
        skipToEnding(photos: 8).tap()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the canvas opened")
        save.tap()
    }

    /// The toast names the month, VoiceOver hears it once, and the generic
    /// "Saved to your star jar" is not said.
    private func assertTheToastNamesTheMonth(_ shotName: String) {
        let toast = app.descendants(matching: .any).matching(identifier: "jar.toast").firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 10), "the save says where the star went")
        XCTAssertEqual(toast.label, pastMonthToast)
        shot(shotName)
        let heard = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.announced.contains(self.pastMonthToast)
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [heard], timeout: 3), .completed, "VoiceOver hears it: \(announced)")
        sleep(2)
        let lines = announced
        XCTAssertEqual(lines.filter { $0 == pastMonthToast }.count, 1, "said once: \(lines)")
        XCTAssertFalse(lines.contains("Saved to your star jar"), "not the generic line: \(lines)")
    }

    func testAPastMonthPushSaveNamesItsMonth() {
        savePastMonthPush()
        assertTheToastNamesTheMonth("i259-past-month-toast")
    }

    /// QA 2026-12-01 #5: leaving the app mid-fold cuts it short; the toast
    /// (and its VoiceOver line) waits for the app to be back, rather than
    /// showing and going while nobody sees it.
    func testAPastMonthToastWaitsForTheAppToComeBack() {
        savePastMonthPush()
        // The fold under way, well before it docks (1.8 s).
        Thread.sleep(forTimeInterval: 0.8)
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        assertTheToastNamesTheMonth("i259-past-month-toast-on-return")
    }

    /// Under Reduce Motion the page fades to its star, which fades out
    /// where it is; the same toast follows.
    func testAPastMonthPushSaveNamesItsMonthUnderReduceMotion() {
        savePastMonthPush(["-REDUCE_MOTION"])
        assertTheToastNamesTheMonth("i259-past-month-toast-reduce-motion")
    }
}
