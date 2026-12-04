import XCTest
@testable import MiraNote

/// Q4A (team lead, 2026-12-02): the Voice tool records a sound kept on the
/// page, so it is "Voice note" with a waveform icon; the mic glyph means
/// dictation only.
final class VoiceNoteToolTests: XCTestCase {
    func testTheVoiceToolIsCalledVoiceNote() {
        XCTAssertEqual(EditorMode.voice.title, "Voice note")
    }

    func testTheVoiceToolIconIsNotTheDictationMic() throws {
        let icon = try svg(EditorMode.voice.iconAsset)
        let mic = try svg("mira.dictation.mic")
        XCTAssertNotEqual(icon, mic)
        // The old icon drew a mic: a capsule body over a stand.
        XCTAssertFalse(icon.contains("C8.62222 3.05664"), "the tool still draws a mic")
        XCTAssertTrue(icon.contains("voice note"), "the waveform glyph")
    }

    private func svg(_ asset: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Assets.xcassets/\(asset).imageset")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: folder.path)
            .first { $0.hasSuffix(".svg") || $0.hasSuffix(".pdf") })
        let data = try Data(contentsOf: folder.appendingPathComponent(file))
        return try XCTUnwrap(String(bytes: data, encoding: .utf8), "\(asset) is not UTF-8 text")
    }
}
