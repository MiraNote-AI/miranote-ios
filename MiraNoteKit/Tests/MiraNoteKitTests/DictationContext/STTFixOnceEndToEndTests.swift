import Foundation
import XCTest
@testable import MiraNoteKit

/// "Fix once, right next time" against a live voice-to-text + stt-funasr
/// backend on this Mac: each case starts from an empty on-device profile,
/// dictates a clip whose term the server mishears, makes the user's fix
/// through the same store calls the canvas editor makes, and dictates
/// again with the context the store now sends. Same opt-in as
/// `STTEndToEndTests`: skipped unless `STT_E2E_BASE_URL` names a temporary
/// backend (no default) and `STT_E2E_DATA_DIR` points at the stt-eval
/// dataset root; `STT_E2E_TOKEN` likewise.
/// Only counts and terms are printed, never transcripts.
final class STTFixOnceEndToEndTests: XCTestCase {
    private struct Case {
        let term: String
        /// The span the server writes instead of `term` with no context.
        let misheard: String
        /// Clip paths under the dataset root: the first is dictated and
        /// fixed, every one is dictated again after the fix.
        let clips: [String]
    }

    private static let own = "loop2/data/own/clips/"
    private static let cases = [
        Case(term: "Gloria", misheard: "Glory",
             clips: [own + "own_jul18_0226154.wav", own + "own_jun13_0348455.wav"]),
        Case(term: "sticker", misheard: "PSTicker", clips: [own + "own_jul18_0308431.wav"]),
        Case(term: "confuse", misheard: "confusion", clips: ["data/clips/real_06.wav"]),
        Case(term: "optional", misheard: "option\u{4E86}", clips: [own + "own_jun06_0331802.wav"])
    ]

    private func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func emptyStore() -> DictationContextStore {
        let directory = tempDirectory()
        return DictationContextStore(
            lexiconStore: LexiconStore(file: directory.appendingPathComponent("lexicon.json")),
            correctionStore: CorrectionStore(file: directory.appendingPathComponent("corrections.json")),
            styleStore: DictationStyleStore(file: directory.appendingPathComponent("style.json")),
            debounce: .milliseconds(1)
        )
    }

    /// The app's transcription client, wired to `store` exactly as the
    /// default arguments wire it to `DictationContextStore.shared`.
    private func service(baseURL: URL, store: DictationContextStore) -> LiveVoiceTranscriptionService {
        let environment = ProcessInfo.processInfo.environment
        let token = environment["STT_E2E_TOKEN"] ?? "test-token"
        let client = HTTPClient(session: .shared, betaToken: token, userTokens: nil)
        return LiveVoiceTranscriptionService(
            baseURL: baseURL, client: client, language: "auto", uploadsContext: true,
            contextProvider: { await store.currentContext() },
            textChooser: { raw, clean in await store.chooseText(raw: raw, clean: clean) }
        )
    }

    func testOneCorrectionFixesTheTermNextTime() async throws {
        let baseURL = try STTEndToEndTests.backendURL()
        guard let dataDir = ProcessInfo.processInfo.environment["STT_E2E_DATA_DIR"] else {
            throw XCTSkip("set STT_E2E_DATA_DIR to the stt-eval debug dataset root to run")
        }
        let root = URL(fileURLWithPath: dataDir)
        var fixed = 0

        for testCase in Self.cases {
            let store = emptyStore()
            let transcription = service(baseURL: baseURL, store: store)
            let audio = try Data(contentsOf: root.appendingPathComponent(testCase.clips[0]))
            let name = (testCase.clips[0] as NSString).lastPathComponent

            let empty = await store.currentContext()
            XCTAssertNil(empty, "\(testCase.term): profile should start empty")
            let first = try await transcription.transcribe(audio: audio, filename: name, history: nil)
            let wrong = first.contains(testCase.misheard) && !first.contains(testCase.term)
            print("STTFixOnce: term=\(testCase.term) clip=\(name) run1 chars=\(first.count) "
                  + "has_term=\(first.contains(testCase.term)) has_misheard=\(first.contains(testCase.misheard))")
            guard wrong else {
                XCTFail("\(testCase.term): run 1 was expected to mishear it as \(testCase.misheard)")
                continue
            }

            // The user's fix, through the editor's own calls: the insertion
            // lands, the user retypes the misheard span, the session ends.
            let itemID = UUID()
            await store.noteDictationBaseline(itemID: itemID, text: first, words: first)
            await store.captureCorrection(
                itemID: itemID,
                currentText: first.replacingOccurrences(of: testCase.misheard, with: testCase.term)
            )
            let context = await store.currentContext()
            let learned = try XCTUnwrap(context, "\(testCase.term): nothing learned")
            print("STTFixOnce: term=\(testCase.term) learned corrections=\(learned.corrections.count) "
                  + "pairs=\(learned.corrections.map { "\($0.from)->\($0.to)" }) hotwords=\(learned.hotwords)")
            XCTAssertTrue(learned.hotwords.contains(testCase.term), "\(testCase.term): not a hotword after the fix")

            for clip in testCase.clips {
                let clipName = (clip as NSString).lastPathComponent
                let again = try await transcription.transcribe(
                    audio: try Data(contentsOf: root.appendingPathComponent(clip)), filename: clipName, history: nil
                )
                let right = again.contains(testCase.term)
                print("STTFixOnce: term=\(testCase.term) clip=\(clipName) run2 chars=\(again.count) has_term=\(right)")
                XCTAssertTrue(right, "\(testCase.term): run 2 on \(clipName) still misses it")
                if right { fixed += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(fixed, 3, "fewer than 3 terms fixed after one correction")
    }
}
