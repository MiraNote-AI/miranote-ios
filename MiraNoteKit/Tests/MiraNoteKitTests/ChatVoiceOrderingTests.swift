import XCTest
@testable import MiraNoteKit

/// Harness seed 104550386822017: hold, slide away, hold again; the first
/// take's mic then fails to come up (late), the second's comes up. The
/// failure is the first take's: the second records on, and its words land
/// (the failure's hint still shows). Before, the failure ended the second
/// take and left its mic on unseen.
///
/// A start's slot in `mics.starts` is the order it reaches the gate, not
/// the order of the presses: each start gets there by way of the global
/// executor, so a second take pressed at once could get there first, take
/// the first's failure and end itself (#334). Each take is held at its mic
/// before the next press, so slot 0 is the first take's and slot 1 the
/// second's; the two tests land the failure before and after the second
/// take's mic comes up.
@MainActor
final class ChatVoiceOrderingTests: XCTestCase {
    func testALateStartFailureOfASlidAwayTakeLeavesTheNewTakeRecording() async {
        let mics = MicLedger()
        let transcriber = GatedTranscription()
        let viewModel = makeViewModel(mics: mics, transcriber: transcriber)
        let held = await slideAwayWhileTheMicComesUp(viewModel, mics: mics)
        XCTAssertTrue(held, "both takes' mics are coming up")

        mics.starts.release(0, .failure(GateError()))
        let failed = await eventually { viewModel.hint != nil }
        XCTAssertTrue(failed, "the first take's failure landed")
        guard case .recording = viewModel.voice else {
            return XCTFail("the second take was ended by the first's failure")
        }
        mics.starts.release(1, .success(()))
        let live = await eventually { mics.live == 1 }
        XCTAssertTrue(live, "the second take's mic came up")

        await finishTheSecondTake(viewModel, mics: mics, transcriber: transcriber)
    }

    func testAStartFailureLandingAfterTheNewTakesMicCameUpLeavesItRecording() async {
        let mics = MicLedger()
        let transcriber = GatedTranscription()
        let viewModel = makeViewModel(mics: mics, transcriber: transcriber)
        let held = await slideAwayWhileTheMicComesUp(viewModel, mics: mics)
        XCTAssertTrue(held, "both takes' mics are coming up")

        mics.starts.release(1, .success(()))
        let live = await eventually { mics.live == 1 }
        XCTAssertTrue(live, "the second take's mic came up")
        mics.starts.release(0, .failure(GateError()))
        let failed = await eventually { viewModel.hint != nil }
        XCTAssertTrue(failed, "the first take's failure landed")
        guard case .recording = viewModel.voice else {
            return XCTFail("the second take was ended by the first's failure")
        }

        await finishTheSecondTake(viewModel, mics: mics, transcriber: transcriber)
    }

    private func makeViewModel(mics: MicLedger, transcriber: GatedTranscription) -> ChatViewModel {
        ChatViewModel(
            service: MessageCapturingChat(), studio: MockImageStudioService(), transcription: transcriber,
            makeRecorder: { mics.makeRecorder() },
            imageStore: ImageFileStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("ChatVoiceOrderingTests-\(UUID().uuidString)"))
        )
    }

    /// Hold, slide away, hold again, the first take's mic still coming up
    /// (as behind the permission alert). True once both starts are held,
    /// the first take's in slot 0 and the second's in slot 1.
    private func slideAwayWhileTheMicComesUp(_ viewModel: ChatViewModel, mics: MicLedger) async -> Bool {
        viewModel.startVoice()
        guard await eventually({ mics.starts.pending == 1 }) else { return false }
        viewModel.cancelVoice()
        viewModel.startVoice()
        return await eventually { mics.starts.pending == 2 }
    }

    private func finishTheSecondTake(
        _ viewModel: ChatViewModel, mics: MicLedger, transcriber: GatedTranscription,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let finishing = Task { _ = await viewModel.finishVoice() }
        transcriber.calls.releaseNext(.success("lunch with Sam"))
        await finishing.value
        XCTAssertEqual(viewModel.draft, "lunch with Sam", file: file, line: line)
        XCTAssertEqual(mics.live, 0, "a microphone left on", file: file, line: line)
    }
}
