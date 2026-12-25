import XCTest
@testable import MiraNoteKit

/// A page the user starts wears Warm Light sand (#354); pages from before,
/// and seeds, keep the gradient ("").
@MainActor
final class NewPageColorTests: XCTestCase {
    func testStartMemoryStartsOnSand() {
        XCTAssertEqual(HomeViewModel().startMemory().pageColorName, Memory.newPageColor)
        XCTAssertEqual(Memory.newPageColor, "#F5EBE1")
    }

    func testAnEmptyNewPageIsBlankUntilItHasAnElement() {
        let editor = CanvasViewModel(memory: HomeViewModel().startMemory())
        XCTAssertTrue(editor.isBlankPage, "sand alone is not a choice the user made")
        _ = editor.addText("hello", at: CGPoint(x: 100, y: 100))
        XCTAssertFalse(editor.isBlankPage)
    }

    func testUndoAfterPickingAColorReturnsToSand() {
        let editor = CanvasViewModel(memory: HomeViewModel().startMemory())
        editor.setPageColor("#D6E3D4")
        XCTAssertFalse(editor.isBlankPage)
        editor.undo()
        XCTAssertEqual(editor.memory.pageColorName, Memory.newPageColor)
    }

    func testAPageDecodedWithoutAColorKeepsTheGradient() throws {
        let legacy = """
        {"id":"00000000-0000-0000-0000-000000000005","title":"old page",
         "body":"","createdAt":700000000,"memoryDate":700000000,"items":[]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let memory = try decoder.decode(Memory.self, from: Data(legacy.utf8))
        XCTAssertEqual(memory.pageColorName, "")
        XCTAssertEqual(Memory().pageColorName, "", "the init's default stays the gradient")
    }

    // A new page's sand counts as the default backdrop for the chip.
    func testBackgroundChipShowsOnANewSandPageWithContent() {
        let coordinator = MiraCanvasCoordinator(text: ScriptedText(), chat: ScriptedChat())
        let sand = CanvasViewModel(memory: HomeViewModel().startMemory())
        _ = sand.addText("small words", at: CGPoint(x: 100, y: 100))
        XCTAssertTrue(coordinator.suggestions(for: sand).contains(MiraCanvasCoordinator.changeBackgroundChip))
    }

    // Mira's clear lands on sand, from the gradient or a painted, colored
    // page, in one undo step.
    func testMiraClearLandsOnSand() {
        let gradient = CanvasViewModel(memory: Memory())
        gradient.clearPageBackground()
        XCTAssertEqual(gradient.memory.pageColorName, Memory.newPageColor, "a saved gradient page turns sand")
        gradient.undo()
        XCTAssertEqual(gradient.memory.pageColorName, "")

        var memory = Memory(backgroundFileName: "dusk.png", backgroundSummary: "a dusk sky")
        memory.pageColorName = "#E5D9F0"
        let painted = CanvasViewModel(memory: memory)
        painted.clearPageBackground()
        XCTAssertEqual(painted.memory.pageColorName, Memory.newPageColor)
        XCTAssertEqual(painted.memory.backgroundFileName, "")
        XCTAssertEqual(painted.memory.backgroundSummary, "")
        painted.undo()
        XCTAssertEqual(painted.memory.pageColorName, "#E5D9F0")
        XCTAssertEqual(painted.memory.backgroundFileName, "dusk.png")
    }

    func testMiraClearOnPlainSandChangesNothing() {
        let editor = CanvasViewModel(memory: HomeViewModel().startMemory())
        editor.clearPageBackground()
        XCTAssertEqual(editor.memory.pageColorName, Memory.newPageColor)
        XCTAssertFalse(editor.canUndo, "no empty undo step")
    }

    // The Background tool's slash dot still means the gradient.
    func testToolResetStillGoesToTheGradient() {
        let editor = CanvasViewModel(memory: HomeViewModel().startMemory())
        editor.resetPageBackground()
        XCTAssertEqual(editor.memory.pageColorName, "")
        editor.undo()
        XCTAssertEqual(editor.memory.pageColorName, Memory.newPageColor)
    }
}
