import XCTest

/// The words of the block being written, selected with a double tap as a
/// person does: the -UITEST probe gives each word's center on screen
/// (`writingWords`) and the block's selection (`writingSelection`).
class TextSelectionAITestCase: TextToolUITestCase {
    var field: XCUIElement { any("canvas.textEditor") }
    var ask: XCUIElement { app.descendants(matching: .any)["writing.ask"] }
    var go: XCUIElement { app.buttons["writing.send"] }

    let walk = "we walked until the lights came on"
    let lunch = "Lunch with Mei by the river. The ducks were loud."

    /// A new block with `words`, still being written. The simulator's
    /// keyboard now and then doubles a key ("came onn"): the words are then
    /// typed once more.
    func writeBlock(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["mode.text"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
        field.typeText(words)
        if !waitForField("==", words, timeout: 2) {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: fieldValue().count))
            field.typeText(words)
        }
        XCTAssertTrue(waitForField("==", words), "wrote: \(fieldValue())", file: file, line: line)
    }

    func writingSelection() -> String { canvasState()["writingSelection"] as? String ?? "" }

    /// `words`' UTF-16 range in `text`, as the probe writes it.
    func range(of words: String, in text: String) -> String {
        let found = (text as NSString).range(of: words)
        return "\(found.location)..<\(NSMaxRange(found))"
    }

    func waitForSelection(_ expected: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if writingSelection() == expected { return true }
            usleep(100_000)
        }
        return false
    }

    /// Double-taps `word` in the block, as a person selects it.
    func select(_ word: String, in text: String, file: StaticString = #filePath, line: UInt = #line) {
        var center: [Double]?
        let deadline = Date().addingTimeInterval(5)
        while center == nil, Date() < deadline {
            center = (canvasState()["writingWords"] as? [String: [Double]])?[word]
            if center == nil { usleep(100_000) }
        }
        guard let center, center.count == 2 else {
            return XCTFail("no center for '\(word)' on the probe", file: file, line: line)
        }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: center[0], dy: center[1])).doubleTap()
        XCTAssertTrue(waitForSelection(range(of: word, in: text)),
                      "'\(word)' selected: \(writingSelection())", file: file, line: line)
    }

    /// A single tap on `word`: the caret, no selection.
    func putCaret(on word: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let center = (canvasState()["writingWords"] as? [String: [Double]])?[word] else {
            return XCTFail("no center for '\(word)'", file: file, line: line)
        }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: center[0], dy: center[1])).tap()
    }

    /// The Polish row (the sparkle), then a chip.
    func openPolishRow(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["style.ai"].waitForExistence(timeout: 5), file: file, line: line)
        app.buttons["style.ai"].tap()
        XCTAssertTrue(app.buttons["style.ai.clean"].waitForExistence(timeout: 5), file: file, line: line)
    }

    func chip(_ name: String) -> XCUIElement { app.buttons["style.ai.\(name)"] }

    func undoDepth() -> Int { canvasState()["undoDepth"] as? Int ?? -1 }

    func caption(_ words: String) -> XCUIElement {
        app.staticTexts["Selected words: \u{201C}\(words)\u{201D}"]
    }

    /// The caret in the chat box (the block keeps its selection, undrawn),
    /// then `words` typed there.
    func askInTheBox(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        ask.tap()
        XCTAssertTrue(waitForCaret(in: ask), "the caret is in the chat box", file: file, line: line)
        ask.typeText(words)
    }
}

/// #238: text AI on the words selected in the block being written. Clean
/// up and the chat box's Go change only those words; Expand adds its
/// sentences after the sentence where they end (E3). The new words show
/// selected; Original text and one header Undo put the old words back,
/// selected again. Under -UITEST the selected words get the mock's own
/// answers: "(cleaned -- mock) ", "(rewritten -- mock) " before them, and
/// " Added by Mira." at the insert point. A caret, the whole block, and
/// typing keep today's whole-block calls.
///
/// Words are selected as a person does, with a double tap: the -UITEST
/// probe gives each word's center on screen (`writingWords`) and the
/// block's selection (`writingSelection`, "20..<26").
final class TextSelectionAIUITests: TextSelectionAITestCase {
    // MARK: 1-4: Clean up on selected words

    /// 1. Clean up changes only the selected words.
    func testCleanUpChangesOnlyTheSelectedWords() {
        writeBlock(walk)
        select("lights", in: walk)
        openPolishRow()
        chip("clean").tap()
        XCTAssertTrue(waitForField("==", "we walked until the (cleaned -- mock) lights came on"),
                      "only 'lights' is sent and changed: \(fieldValue())")
    }

    /// 2. The new words are selected after the model writes them, and stay
    /// selected (plan.md PR 3, first task). The selection is sampled for
    /// four seconds after the words land.
    func testTheNewWordsAreSelectedAfterTheModelWrite() {
        writeBlock(walk)
        select("lights", in: walk)
        openPolishRow()
        chip("clean").tap()
        let cleaned = "we walked until the (cleaned -- mock) lights came on"
        XCTAssertTrue(waitForField("==", cleaned), fieldValue())
        let expected = range(of: "(cleaned -- mock) lights", in: cleaned)
        // The probe refreshes every 0.25 s, and one read of it takes about a
        // second on the simulator.
        var samples: [(at: Double, range: String)] = []
        let start = Date()
        while Date().timeIntervalSince(start) < 4 {
            samples.append((Date().timeIntervalSince(start), writingSelection()))
            usleep(100_000)
        }
        let trail = samples.map { String(format: "%.2f s %@", $0.at, $0.range) }
        print("TEST2 writingSelection after the words landed: \(trail)")
        let settled = samples.filter { $0.at >= 1 }
        XCTAssertGreaterThanOrEqual(settled.count, 2, "\(trail)")
        XCTAssertTrue(settled.allSatisfy { $0.range == expected },
                      "selected, and still selected a second later: \(trail)")
        XCTAssertEqual(canvasState()["lastAnnouncement"] as? String, "Changed the selected words.")
    }

    /// 3. Original text puts the words back, with them selected.
    func testOriginalTextPutsTheWordsBackSelected() {
        writeBlock(walk)
        select("lights", in: walk)
        openPolishRow()
        chip("clean").tap()
        XCTAssertTrue(waitForField("==", "we walked until the (cleaned -- mock) lights came on"), fieldValue())
        chip("original").tap()
        XCTAssertTrue(waitForField("==", walk), fieldValue())
        XCTAssertTrue(waitForSelection(range(of: "lights", in: walk)), "'lights' selected: \(writingSelection())")
    }

    /// 4. One header Undo after leaving the row: the block as it was, the
    /// words selected again, and one undo step for the session.
    func testOneHeaderUndoRestoresTheSelectedWords() {
        writeBlock(walk)
        select("lights", in: walk)
        let depth = undoDepth()
        openPolishRow()
        chip("clean").tap()
        XCTAssertTrue(waitForField("==", "we walked until the (cleaned -- mock) lights came on"), fieldValue())
        app.buttons["text.row.back"].tap()
        XCTAssertTrue(app.buttons["keyboard.done"].waitForExistence(timeout: 5))
        XCTAssertEqual(undoDepth(), depth + 1, "the session is one undo step")
        app.buttons["editor.undo"].tap()
        XCTAssertTrue(waitForField("==", walk), "one Undo: \(fieldValue())")
        XCTAssertTrue(waitForSelection(range(of: "lights", in: walk)), "'lights' selected: \(writingSelection())")
    }

    // MARK: 5: Go on selected words

    /// 5. The chat box names the selected words, and Go rewrites only them:
    /// no chip selected (H3A), the new words selected in the block.
    func testGoRewritesOnlyTheSelectedWords() {
        writeBlock(walk)
        select("lights", in: walk)
        ask.tap()
        XCTAssertTrue(waitForCaret(in: ask))
        XCTAssertTrue(caption("lights").waitForExistence(timeout: 3), "the caption names the words")
        ask.typeText("make it warmer")
        go.tap()
        let rewritten = "we walked until the (rewritten -- mock) lights came on"
        XCTAssertTrue(waitForField("==", rewritten), fieldValue())
        for name in ["original", "clean", "expand"] {
            XCTAssertFalse(chip(name).isSelected, "no chip is selected: \(name)")
        }
        XCTAssertTrue(waitForSelection(range(of: "(rewritten -- mock) lights", in: rewritten)),
                      "the new words are selected: \(writingSelection())")
        XCTAssertEqual(canvasState()["lastAnnouncement"] as? String, "Changed the selected words.")
    }

    // MARK: 6-7: Expand

    /// 6. Expand inserts after the sentence where the selection ends (E3);
    /// Original removes it; one Undo after leaving gives the block back.
    func testExpandInsertsAfterTheSentence() {
        writeBlock(lunch)
        select("Mei", in: lunch)
        openPolishRow()
        chip("expand").tap()
        let expanded = "Lunch with Mei by the river. Added by Mira. The ducks were loud."
        XCTAssertTrue(waitForField("==", expanded), fieldValue())
        XCTAssertTrue(waitForSelection(range(of: "Added by Mira.", in: expanded)),
                      "the added sentence is selected: \(writingSelection())")
        XCTAssertEqual(canvasState()["lastAnnouncement"] as? String, "Mira added: Added by Mira.")

        chip("original").tap()
        XCTAssertTrue(waitForField("==", lunch), "Original removes the sentence: \(fieldValue())")
        XCTAssertTrue(waitForSelection(range(of: "Mei", in: lunch)), writingSelection())

        let depth = undoDepth()
        chip("expand").tap()
        XCTAssertTrue(waitForField("==", expanded), fieldValue())
        app.buttons["text.row.back"].tap()
        XCTAssertTrue(app.buttons["keyboard.done"].waitForExistence(timeout: 5))
        XCTAssertEqual(undoDepth(), depth + 1)
        app.buttons["editor.undo"].tap()
        XCTAssertTrue(waitForField("==", lunch), "one Undo: \(fieldValue())")
        XCTAssertTrue(waitForSelection(range(of: "Mei", in: lunch)), "'Mei' selected: \(writingSelection())")
    }

    /// 7. A selection in the last sentence: only whitespace follows its
    /// insert point, so it is today's Expand (the whole block, the mock's
    /// closing line), with the addition selected.
    func testExpandWithASelectionInTheLastSentenceIsTodaysExpand() {
        writeBlock(walk)
        select("lights", in: walk)
        openPolishRow()
        chip("expand").tap()
        let expanded = walk + "\n\n(expanded draft -- mock)"
        XCTAssertTrue(waitForField("==", expanded), fieldValue())
        XCTAssertTrue(waitForSelection(range(of: "(expanded draft -- mock)", in: expanded)),
                      "the addition is selected: \(writingSelection())")
    }

    // MARK: 8-10: Guards, the whole block as today

    /// 8. Guard: with only a caret, Clean up, Expand and Go act on the
    /// whole block, as before #238.
    func testACaretKeepsTheWholeBlock() {
        writeBlock(walk)
        openPolishRow()
        chip("clean").tap()
        sleep(1)
        XCTAssertEqual(fieldValue(), walk, "the mock's whole-block Clean up returns the block")
        chip("expand").tap()
        XCTAssertTrue(waitForField("==", walk + "\n\n(expanded draft -- mock)"), fieldValue())
        chip("original").tap()
        XCTAssertTrue(waitForField("==", walk), fieldValue())
        askInTheBox("make it warmer")
        XCTAssertFalse(caption("lights").exists)
        go.tap()
        XCTAssertTrue(waitForField("==", "(rewritten -- mock) " + walk), fieldValue())
    }

    /// 9. Guard: a triple tap selects the one paragraph, the whole block:
    /// the whole-block calls.
    func testATripleTapTakesTheWholeBlockCalls() {
        writeBlock(walk)
        field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        XCTAssertTrue(waitForSelection("0..<\(walk.utf16.count)"), "the whole block: \(writingSelection())")
        openPolishRow()
        chip("expand").tap()
        XCTAssertTrue(waitForField("==", walk + "\n\n(expanded draft -- mock)"), fieldValue())
        chip("clean").tap()
        sleep(1)
        XCTAssertEqual(fieldValue(), walk, "the whole-block Clean up, as before")
    }

    /// 10. Guard: typing ends the selected words' scope. With "lights"
    /// selected and the row open, a typed letter replaces them, and Clean
    /// up sends the whole block.
    func testTypingEndsTheScope() {
        writeBlock(walk)
        select("lights", in: walk)
        openPolishRow()
        field.typeText("x")
        let typed = "we walked until the x came on"
        XCTAssertTrue(waitForField("==", typed), fieldValue())
        chip("clean").tap()
        sleep(1)
        XCTAssertEqual(fieldValue(), typed, "the whole block, as the mock returns it")
        XCTAssertFalse(fieldValue().contains("(cleaned -- mock)"))
    }

    // MARK: 11-13

    /// 11. Other words selected while a version shows: that version is
    /// kept, and the next chip starts on the new words. Two undo steps.
    func testOtherWordsWhileAVersionShows() {
        writeBlock(walk)
        select("lights", in: walk)
        let depth = undoDepth()
        openPolishRow()
        chip("clean").tap()
        let first = "we walked until the (cleaned -- mock) lights came on"
        XCTAssertTrue(waitForField("==", first), fieldValue())
        select("walked", in: first)
        chip("clean").tap()
        let both = "we (cleaned -- mock) walked until the (cleaned -- mock) lights came on"
        XCTAssertTrue(waitForField("==", both), fieldValue())
        app.buttons["text.row.back"].tap()
        XCTAssertTrue(app.buttons["keyboard.done"].waitForExistence(timeout: 5))
        XCTAssertEqual(undoDepth(), depth + 2, "two undo steps")
    }

    /// 12. The caption comes and goes: words selected, then the box; then a
    /// caret in the block, then the box -- no caption, and Go rewrites the
    /// whole block.
    func testTheCaptionComesAndGoes() {
        writeBlock(walk)
        select("lights", in: walk)
        ask.tap()
        XCTAssertTrue(waitForCaret(in: ask))
        XCTAssertTrue(caption("lights").waitForExistence(timeout: 3), "the caption shows")

        putCaret(on: "walked")
        XCTAssertTrue(waitForCaret(in: field), "the caret is back in the block")
        XCTAssertTrue(waitForSelection(""), "a caret: \(writingSelection())")
        askInTheBox("make it warmer")
        XCTAssertFalse(caption("lights").exists, "no caption with a caret")
        go.tap()
        XCTAssertTrue(waitForField("==", "(rewritten -- mock) " + walk), "the whole block: \(fieldValue())")
    }

    /// 13. Guard: the system's edit menu after a double tap, unchanged. Its
    /// compact bar shows Paste in AutoFill's place when the pasteboard has
    /// text (an earlier test's paste), so the pasteboard starts empty.
    func testTheEditMenuIsTheSystems() {
        UIPasteboard.general.items = []
        writeBlock(walk)
        select("lights", in: walk)
        XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 3), "the edit menu shows")
        let items = app.menuItems.allElementsBoundByIndex.map(\.label)
        print("TEST13 edit menu: \(items)")
        for item in ["Cut", "Copy", "Replace\u{2026}", "AutoFill"] {
            XCTAssertTrue(app.menuItems[item].exists, "\(item) in the edit menu: \(items)")
        }
        XCTAssertFalse(app.menuItems.matching(NSPredicate(format: "label CONTAINS 'Mira'")).firstMatch.exists)
    }
}
