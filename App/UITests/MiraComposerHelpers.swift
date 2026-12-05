import UIKit
import XCTest

/// Asking Mira from the canvas (handoff screen 06): the composer opens the
/// Mira canvas chat, the question is typed in its box at the bottom, and
/// Return (the keyboard's Go) sends it.
extension XCUIApplication {
    /// The composer at rest; its label is the waiting draft, or the
    /// placeholder.
    var miraComposer: XCUIElement { buttons["mira.composer"] }

    /// The chat's question field (a text view; Return sends).
    var miraInput: XCUIElement { descendants(matching: .any)["mira.input"].firstMatch }

    /// Pastes `text` into `field` through the system edit menu, as a person
    /// pastes (the pasteboard is shared with the simulator's apps).
    func paste(_ text: String, into field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        UIPasteboard.general.string = text
        field.press(forDuration: 1.2)
        // A menu item or a button, depending on the iOS edit menu.
        let item = descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Paste' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.menuItem.rawValue, XCUIElement.ElementType.button.rawValue
        )).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the edit menu offers Paste", file: file, line: line)
        item.tap()
    }

    /// A tap on the empty page below a block lets go of the selection. With
    /// a text block selected the composer refines it in place (F6B); with
    /// nothing selected it opens the chat: the way there from a selected
    /// block, as after Back from writing one.
    func letGoOfTheSelection() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
    }

    func openMiraChat(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(miraComposer.waitForExistence(timeout: 5), "the composer is up", file: file, line: line)
        miraComposer.tap()
        XCTAssertTrue(miraInput.waitForExistence(timeout: 5), "the chat opens", file: file, line: line)
    }

    /// Home's ask bar, a button: one tap opens the Mira chat.
    var homeAsk: XCUIElement { buttons["home.ask"] }

    /// The Mira chat's field (a text view; Return sends).
    var chatField: XCUIElement { descendants(matching: .any)["chat.field"] }

    /// Opens the Mira chat from Home's ask bar and sends `words` from its
    /// field, which has the keyboard without a tap.
    func askFromHome(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(homeAsk.waitForExistence(timeout: 8), "Home's ask bar is up", file: file, line: line)
        homeAsk.tap()
        XCTAssertTrue(chatField.waitForExistence(timeout: 5), "the chat opens", file: file, line: line)
        chatField.typeText(words)
        buttons["chat.send"].tap()
    }

    func askMira(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        openMiraChat(file: file, line: line)
        miraInput.tap()
        miraInput.typeText(words + "\n")
    }

    // MARK: Dictation (tap the mic, then the check or x)

    /// The composer's take, by its mic's identifier: `style.mic` (the
    /// writing box) or `mira.dictation` (the canvas chat).
    func micListening(_ mic: String) -> XCUIElement { descendants(matching: .any)["\(mic).listening"] }
    func micWritingDown(_ mic: String) -> XCUIElement { descendants(matching: .any)["\(mic).writingDown"] }

    /// Taps the mic: the take listens until the check or x.
    func startTake(_ mic: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = buttons[mic]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the mic is up", file: file, line: line)
        button.tap()
        XCTAssertTrue(buttons["\(mic).finish"].waitForExistence(timeout: 5), "the take listens", file: file, line: line)
    }

    func finishTake(_ mic: String) { buttons["\(mic).finish"].tap() }
    func cancelTake(_ mic: String) { buttons["\(mic).cancel"].tap() }

    /// A take `seconds` long, finished with the check.
    func take(_ mic: String, seconds: TimeInterval = 0.8, file: StaticString = #filePath, line: UInt = #line) {
        startTake(mic, file: file, line: line)
        Thread.sleep(forTimeInterval: seconds)
        finishTake(mic)
    }

    /// The mic is at rest: no take listening or being written down.
    func micAtRest(_ mic: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if !micListening(mic).exists, !micWritingDown(mic).exists, buttons[mic].exists { return true }
            usleep(100_000)
        } while Date() < deadline
        return false
    }
}
