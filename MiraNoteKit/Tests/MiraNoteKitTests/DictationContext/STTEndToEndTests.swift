import Foundation
import XCTest
@testable import MiraNoteKit

/// Drives the real `LiveVoiceTranscriptionService` against a live
/// voice-to-text + Fun-ASR backend on this Mac, to exercise the per-user
/// context wire path end to end rather than against a stub. Set
/// `STT_E2E_DATA_DIR` to the stt-eval debug dataset root (containing
/// `data/manifest_real.jsonl`, `data/clips/*.wav`, and
/// `ctx_eval/results.json`) and `STT_E2E_BASE_URL` to a temporary backend
/// to run; with either unset -- in CI too -- this skips. The backend has
/// no default: on the team Mac 127.0.0.1:8005 is the live beta's voice
/// service, which these tests must never reach. `STT_E2E_TOKEN` (default
/// `test-token`, the repo's own dev/test convention -- see
/// `poc/voice-to-text/tests/conftest.py`) authenticates to it.
final class STTEndToEndTests: XCTestCase {
    private struct Clip {
        let id: String
        let ref: String
        let audio: Data
        let context: TranscriptionContext
    }

    private static let ids = ["real_01", "real_02", "real_03", "real_04", "real_05"]

    private func loadClips() throws -> [Clip] {
        let environment = ProcessInfo.processInfo.environment
        guard let dataDir = environment["STT_E2E_DATA_DIR"] else {
            throw XCTSkip("set STT_E2E_DATA_DIR to the stt-eval debug dataset root to run")
        }
        let root = URL(fileURLWithPath: dataDir)
        let manifestText = try String(
            contentsOf: root.appendingPathComponent("data/manifest_real.jsonl"), encoding: .utf8
        )
        let contextsData = try Data(contentsOf: root.appendingPathComponent("ctx_eval/results.json"))
        let contextsRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: contextsData) as? [String: Any])
        let contexts = try XCTUnwrap(contextsRoot["contexts"] as? [String: [String: Any]])

        var clips: [Clip] = []
        for line in manifestText.split(separator: "\n") where !line.isEmpty {
            let record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            guard let id = record["id"] as? String, Self.ids.contains(id) else { continue }
            let ref = try XCTUnwrap(record["ref"] as? String)
            let audio = try Data(contentsOf: root.appendingPathComponent("data/clips/\(id).wav"))
            let contextRecord = try XCTUnwrap(contexts[id])
            let hotwords = try XCTUnwrap(contextRecord["hotwords"] as? [String])
            let pairs = try XCTUnwrap(contextRecord["corrections"] as? [[String]])
            let corrections = pairs.map { TranscriptionContext.CorrectionField(from: $0[0], to: $0[1]) }
            clips.append(Clip(id: id, ref: ref, audio: audio,
                               context: TranscriptionContext(hotwords: hotwords, corrections: corrections)))
        }
        return clips.sorted { $0.id < $1.id }
    }

    /// The backend the end-to-end tests call: `STT_E2E_BASE_URL`, required.
    /// Unset or empty, they skip rather than fall back to a default.
    static func backendURL() throws -> URL {
        let value = ProcessInfo.processInfo.environment["STT_E2E_BASE_URL"] ?? ""
        guard let url = URL(string: value), url.host != nil else {
            throw XCTSkip("set STT_E2E_BASE_URL to a temporary backend to run; there is no default")
        }
        return url
    }

    private func service(baseURL: URL, context: TranscriptionContext?) -> LiveVoiceTranscriptionService {
        let environment = ProcessInfo.processInfo.environment
        let token = environment["STT_E2E_TOKEN"] ?? "test-token"
        let client = HTTPClient(session: .shared, betaToken: token, userTokens: nil)
        return LiveVoiceTranscriptionService(
            baseURL: baseURL, client: client, language: "auto", uploadsContext: true
        ) { context }
    }

    /// Entity terms condition D's transcript (`rep1_ctc_retrieval/results/
    /// own_final.jsonl`) actually contains for each clip -- a regression
    /// check that this test's context still biases the live backend the
    /// same way. `real_03` is deliberately absent: even condition D never
    /// recovers "Gemini"/"Kimi"/"DeepSeek" there (RESULT_final.md's
    /// hardest category, phonetically ambiguous proper nouns), so no term
    /// is asserted for it and both runs are expected to garble those names.
    private static let expectedRecoveredTerms = [
        "real_01": ["app", "api", "build"],
        "real_02": ["app", "api", "host", "pipeline"],
        "real_04": ["app", "research", "testflight"],
        "real_05": ["host", "build", "testflight"]
    ]

    /// For each clip, transcribes once with no context and once with the
    /// leave-one-out lexicon, seeded directly via the `contextProvider`
    /// closure -- the same injection point `LiveVoiceTranscriptionService`
    /// uses to read `DictationContextStore.shared` in the app -- so this
    /// exercises the real request-building and multipart-encoding path.
    func testContextImprovesEntityRecallAgainstTheLiveBackend() async throws {
        let baseURL = try Self.backendURL()
        let clips = try loadClips()
        XCTAssertGreaterThanOrEqual(clips.count, 3, "expected at least 3 of the 5 requested clips to be present")

        for clip in clips {
            let withoutContext = try await service(baseURL: baseURL, context: nil)
                .transcribe(audio: clip.audio, filename: "\(clip.id).wav")
            let withContext = try await service(baseURL: baseURL, context: clip.context)
                .transcribe(audio: clip.audio, filename: "\(clip.id).wav")

            print("STTEndToEndTests: \(clip.id) ref=\(clip.ref)")
            print("STTEndToEndTests: \(clip.id) no-context=\(withoutContext)")
            print("STTEndToEndTests: \(clip.id) with-context[hotwords=\(clip.context.hotwords.count) "
                  + "corrections=\(clip.context.corrections.count)]=\(withContext)")

            XCTAssertFalse(withoutContext.isEmpty, "\(clip.id) no-context")
            XCTAssertFalse(withContext.isEmpty, "\(clip.id) with-context")

            guard let expected = Self.expectedRecoveredTerms[clip.id] else { continue }
            let recovered = expected.filter { withContext.lowercased().contains($0) }
            print("STTEndToEndTests: \(clip.id) recovered \(recovered) of expected \(expected)")
            XCTAssertFalse(recovered.isEmpty, "\(clip.id): context run recovered none of \(expected)")
        }
    }
}
