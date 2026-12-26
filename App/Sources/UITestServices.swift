#if DEBUG
import Foundation
import MiraNoteKit
import SwiftUI
import UIKit

extension ServiceContainer {
    /// Deterministic services for -UITEST runs: text transforms use the
    /// instant mock; chat and sticker making are keyword-scripted so the
    /// working states, Stop, and the failure card can each be driven on
    /// purpose.
    static let uiTestScripted = ServiceContainer(
        textTransform: UITestLimitedText(),
        voiceTranscription: UITestScriptedTranscription(),
        stickerGeneration: MockStickerGenerationService(),
        styleTransfer: MockStyleTransferService(),
        chat: UITestScriptedChat(),
        imageStudio: UITestScriptedStudio()
    )
}

/// The mock studio, except that a sticker prompt with "slowly" holds long
/// enough to show the generating state, and made stickers are a visible
/// round sticker rather than the mock's 8 pt square.
struct UITestScriptedStudio: ImageStudioService {
    private let mock = MockImageStudioService()

    /// Slower by `-GENERATE_DELAY <ms>`: a picture or backdrop being painted.
    /// A prompt with "fail" throws, as an unreachable backend does. Under
    /// `-AI-LIMIT-REACHED` a backdrop gets the quota 429, as the text
    /// transforms do (UITestLimitedText).
    func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data] {
        let delay = UserDefaults.standard.integer(forKey: "GENERATE_DELAY")
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        if prompt.lowercased().contains("fail") { throw URLError(.notConnectedToInternet) }
        if kind == .background, await UITestLimitedText.limited {
            let live = LiveImageStudioService(baseURL: UITestLimitedText.invalidURL,
                                              client: UITestLimitedText.quotaClient)
            return try await live.generate(kind: kind, prompt: prompt)
        }
        return try await mock.generate(kind: kind, prompt: prompt)
    }

    func generateStickers(prompt: String) async throws -> StickerGeneration {
        if prompt.lowercased().contains("slowly") {
            try await Task.sleep(for: .seconds(8))
        }
        // Two, like the mock (and the backend on most days).
        let count = try await mock.generate(kind: .sticker, prompt: prompt).count
        return StickerGeneration(images: Array(repeating: Self.sampleSticker ?? Self.roundSticker, count: count))
    }

    /// `-STICKER_SAMPLE <SF Symbol>`: a die-cut sticker of that symbol (warm
    /// brown, thick white rim, soft shadow) stands in for the made one, for
    /// screenshots that should look like a real result. The bundled Food
    /// set is 50 px art, too small to show at the preview's 232 pt.
    private static var sampleSticker: Data? {
        guard let name = UserDefaults.standard.string(forKey: "STICKER_SAMPLE"),
              let symbol = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 300))
        else { return nil }
        let side: CGFloat = 480, rim: CGFloat = 16
        let fit = min((side - 4 * rim) / symbol.size.width, (side - 4 * rim) / symbol.size.height)
        let size = CGSize(width: symbol.size.width * fit, height: symbol.size.height * fit)
        let origin = CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2)
        let white = symbol.withTintColor(.white, renderingMode: .alwaysOriginal)
        let brown = symbol.withTintColor(UIColor(red: 0.62, green: 0.40, blue: 0.27, alpha: 1),
                                         renderingMode: .alwaysOriginal)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            context.cgContext.setShadow(offset: CGSize(width: 0, height: 6), blur: 14,
                                        color: UIColor.black.withAlphaComponent(0.22).cgColor)
            context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            for step in 0..<24 {
                let angle = Double(step) / 24 * 2 * .pi
                let offset = CGPoint(x: origin.x + rim * cos(angle), y: origin.y + rim * sin(angle))
                white.draw(in: CGRect(origin: offset, size: size))
            }
            context.cgContext.endTransparencyLayer()
            brown.draw(in: CGRect(origin: origin, size: size))
        }
    }

    func cutout(image: Data, target: String?) async throws -> Data {
        try await mock.cutout(image: image, target: target)
    }

    /// Slower by `-AI_EDIT_DELAY <ms>`; fails with `-AI_EDIT_FAIL` (UITestStylizeFailure).
    func stylize(image: Data, instruction: String) async throws -> Data {
        let delay = UserDefaults.standard.integer(forKey: "AI_EDIT_DELAY")
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        return try await UITestStylizeFailure.stylize(image: image, instruction: instruction, otherwise: mock)
    }

    func outline(image: Data) async throws -> Data {
        try await mock.outline(image: image)
    }

    func describe(image: Data) async throws -> String {
        try await mock.describe(image: image)
    }

    /// A pink disc with a white rim on a clear ground.
    private static let roundSticker: Data = {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240), format: format).pngData { context in
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 8, y: 8, width: 224, height: 224))
            UIColor(red: 0.91, green: 0.55, blue: 0.66, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 22, y: 22, width: 196, height: 196))
        }
    }()
}

/// The mock transcriber, slower by `-TRANSCRIBE_DELAY <ms>` so a test can
/// act while the words are on their way ("Writing it down..."), or with
/// only the process's first take held (`-TRANSCRIBE_FIRST_DELAY <ms>`).
/// `-TIME_TAKES` ends each take's words with how long it recorded
/// (`UITestTimedRecorder`); `-FAIL_FIRST_TAKE` fails the first take,
/// `-CAP_FIRST_TAKE` and `-CAP_SECOND_TAKE` answer that one with the beta
/// plan's 429, `-BUSY_FIRST_TAKE` the first with a 503.
struct UITestScriptedTranscription: VoiceTranscriptionService {
    private let mock = MockVoiceTranscriptionService()
    @MainActor private static var takes = 0

    func transcribe(audio: Data, filename: String) async throws -> String {
        let take = await Self.countTake()
        let delay = UserDefaults.standard.integer(forKey: "TRANSCRIBE_DELAY")
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        let first = UserDefaults.standard.integer(forKey: "TRANSCRIBE_FIRST_DELAY")
        if first > 0, take == 1 { try await Task.sleep(for: .milliseconds(first)) }
        let arguments = ProcessInfo.processInfo.arguments
        if take == 1, arguments.contains("-FAIL_FIRST_TAKE") { throw URLError(.notConnectedToInternet) }
        if take == 1, arguments.contains("-BUSY_FIRST_TAKE") { throw BackendError.server(status: 503, detail: nil) }
        if arguments.contains(take == 1 ? "-CAP_FIRST_TAKE" : "-CAP_SECOND_TAKE"), take <= 2 {
            throw BackendError.limitReached(AILimit(feature: "voice", plan: "beta"))
        }
        let words = try await mock.transcribe(audio: audio, filename: filename)
        if arguments.contains("-TIME_TAKES") {
            return "\(words) (\(String(bytes: audio, encoding: .utf8) ?? "?") s)"
        }
        return words
    }

    @MainActor private static func countTake() -> Int {
        takes += 1
        return takes
    }
}

/// Under `-TIME_TAKES`: a take's audio is how long it recorded, in whole
/// seconds, so a test tells a take cut short from one kept whole.
@MainActor
final class UITestTimedRecorder: AudioRecording {
    private let mock: MockAudioRecorder
    private var started = Date.now

    init(_ mock: MockAudioRecorder) {
        self.mock = mock
    }

    var isRecording: Bool { mock.isRecording }
    var level: Float { mock.level }

    func start() async throws {
        try await mock.start()
        started = .now
    }

    func stop() async throws -> Data {
        _ = try await mock.stop()
        return Data("\(Int(Date.now.timeIntervalSince(started).rounded()))".utf8)
    }
}

/// "slowly" holds the turn long enough to show the working bar; "fail"
/// throws as the live client does with no network; anything else replies instantly -- or after `-CHAT_DELAY <ms>`,
/// so a test can act while a canvas ask (a title) is on its way.
struct UITestScriptedChat: ChatService {
    func reply(
        to message: String, sessionID: String?,
        notes: [ChatNote], page: PageContext?
    ) async throws -> ChatReply {
        let delay = UserDefaults.standard.integer(forKey: "CHAT_DELAY")
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        let lowered = message.lowercased()
        if lowered.contains("fail") {
            throw BackendError.offline
        }
        if lowered.contains("slowly") {
            try await Task.sleep(for: .seconds(8))
        }
        if lowered.contains("draft") {
            return ChatReply(
                text: "Your draft is ready.",
                sessionID: "ui-test",
                pageDraft: ChatPageDraft(title: "Drafted by Mira", body: "warm broth, golden light")
            )
        }
        if let page, let words = Self.scriptedWords(lowered, page: page) {
            return ChatReply(text: "There, a few words for it.", sessionID: "ui-test", textAdditions: [words])
        }
        // Carries markdown on purpose (the bubble must render the bold,
        // never print the asterisks) and a quoted suggestion (the reply
        // card's place chip appears only for quoted payloads).
        return ChatReply(
            text: "A **scripted** reply for UI tests. How about: \"a quiet line for the page\"?",
            sessionID: "ui-test"
        )
    }

    /// Mira's add_text on a canvas turn (ios #166), for the asks the UI
    /// tests type: a title, words about or under the photo (below its
    /// handle), or a short poem where the Text tool puts a new block.
    private static func scriptedWords(_ lowered: String, page: PageContext) -> TextAddition? {
        let photo = page.map.elements.first { $0.kind == "photo" }?.handle
        if lowered.contains("title"), lowered.contains("add ") || lowered.contains("give ") {
            return TextAddition(text: "Morning on the lake", role: .title)
        }
        if lowered.contains("under the photo") || lowered.contains("describe") {
            return TextAddition(text: "Mist over the water, oars at rest.", role: .caption, below: photo)
        }
        if lowered.contains("poem") {
            return TextAddition(text: "Still water, slow light,\nthe oars wait for us.", role: .text)
        }
        return nil
    }
}

/// The chat's camera cover under `-UITEST -CAMERA_COVER`: the system camera
/// cannot be driven, so "Use Photo" stages a canned photo and closes it.
/// The Image tool's Camera sheet uses it the same way (#314).
struct UITestCameraStub: View {
    static var isOn: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-UITEST") && arguments.contains("-CAMERA_COVER")
    }

    let onUse: () -> Void

    var body: some View {
        Button("Use Photo", action: onUse)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .accessibilityIdentifier("camera.stub.use")
    }
}

/// `-OWNER_SHOTS`: screenshots for the owner keep the -UITEST mock services
/// but none of its test-only controls (the Samples pill), so frames match a
/// Release build.
enum OwnerShots {
    static let on = ProcessInfo.processInfo.arguments.contains("-OWNER_SHOTS")
}

/// -UITEST probe counters for render cost: how often the canvas scene's
/// body ran, and how often an on-screen image was decoded. A drag must not
/// move either per frame.
enum RenderCounters {
    // Bumped and read on the main thread (view bodies, the image cache's
    // main-thread callers); a test counter, not state.
    nonisolated(unsafe) static var canvasSceneBodies = 0
    nonisolated(unsafe) static var displayImageDecodes = 0
    /// The last lifted copy's width on screen: it must match the element's.
    nonisolated(unsafe) static var liftedCopyWidth = 0.0
    /// Home's page pictures (#354): bodies of `HomePicture`, and pictures
    /// drawn or decoded by `HomePictures`.
    nonisolated(unsafe) static var homePictureBodies = 0
    nonisolated(unsafe) static var homePictureDraws = 0
}

/// -UITEST only: a scene's state as JSON on an invisible element, for the
/// monkey (MonkeyUITests) to check its invariants after every event.
struct DebugStateProbe: View {
    let state: () -> [String: Any]

    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let json = Self.json(state())
                Text(json)
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .frame(width: 1, height: 1)
                    .accessibilityLabel(json)
                    // Not a static text: the JSON holds every element's
                    // words, and a test's staticTexts query by label must
                    // find the element, never the probe.
                    .accessibilityRemoveTraits(.isStaticText)
                    .accessibilityIdentifier("debug.state")
            }
        }
    }

    static func json(_ state: [String: Any]) -> String {
        var state = state
        // Ground truth for "no microphone left on": every mock recorder on.
        state["micLive"] = MockAudioRecorder.liveCount
        // Ground truth for "Not now sends nothing": requests past AI consent.
        state["aiSent"] = AIConsent.shared.sentRequests
        state["signedIn"] = Account.shared.isSignedIn ? 1 : 0
        state["plus"] = PlusStore.shared.isPlus ? 1 : 0
        state["plusSyncs"] = UITestSubscriptions.synced
        state["sceneBodies"] = RenderCounters.canvasSceneBodies
        state["imageDecodes"] = RenderCounters.displayImageDecodes
        state["homePictureBodies"] = RenderCounters.homePictureBodies
        state["homePictureDraws"] = RenderCounters.homePictureDraws
        state["liftedWidth"] = (RenderCounters.liftedCopyWidth * 10).rounded() / 10
        // Every line announced to VoiceOver so far (`UITestAnnouncement`).
        state["announcements"] = UITestAnnouncement.all
        // Frames Home was on screen so far (`HomeShowing`, #293).
        state["homeFrames"] = HomeShowing.frames
        StarJarProbe.add(to: &state)
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// -UITEST only: how many sent chat photos are on disk (the folder is the
/// process's own), for a test to read from the chat or from Home.
struct ChatPhotoFilesProbe: View {
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let files = try? FileManager.default.contentsOfDirectory(atPath: MiraChatView.photoDirectory.path)
                // Plain numbers, as `debug.imageFiles`: never "1,927".
                Text(verbatim: String(files?.count ?? 0))
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("debug.chatPhotoFiles")
                    .background {
                        Text(verbatim: String(Self.leftBehind))
                            .font(.system(size: 1))
                            .opacity(0.01)
                            .accessibilityIdentifier("debug.chatPhotosLeftBehind")
                    }
            }
        }
    }

    /// Sent chat photos in other launches' folders (#293).
    private static var leftBehind: Int {
        let manager = FileManager.default, tmp = manager.temporaryDirectory
        let own = MiraChatView.photoDirectory.lastPathComponent
        let folders = ((try? manager.contentsOfDirectory(atPath: tmp.path)) ?? [])
            .filter { MiraChatView.isPhotoFolder($0) && $0 != own }
        return folders.reduce(0) { count, folder in
            count + ((try? manager.contentsOfDirectory(atPath: tmp.appendingPathComponent(folder).path))?.count ?? 0)
        }
    }
}

/// -UITEST-TRIGGER only: the scheduled nights as text ("slotDay=belongsTo;..."),
/// read from the scheduler's snapshot, for a test to see the schedule before
/// the debug screen exists.
struct TriggerScheduleProbe: View {
    let controller: TriggerController
    @State private var text = ""

    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-UITEST-TRIGGER") {
            Text(text)
                .font(.system(size: 1))
                .opacity(0.01)
                .frame(width: 1, height: 1)
                .accessibilityIdentifier("debug.triggerSchedule")
                .background { TriggerLedgerProbe(controller: controller) }
                .overlay { TriggerNotifierProbe() }
                .task {
                    while !Task.isCancelled {
                        let snapshot = await controller.scheduler.snapshot()
                        text = snapshot.days.compactMap { day in
                            day.entry.map { "\(day.slotDay)=\($0.belongsTo)" }
                        }.joined(separator: ";")
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
        }
    }
}

/// -UITEST-TRIGGER only: the ledger as text ("pushId:made:<page>" or "pushId:none" per row, then ":debug" for
/// a debug push, ";"-joined): whether a page was made, and which, and how the push was counted.
struct TriggerLedgerProbe: View {
    let controller: TriggerController
    @State private var text = ""

    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-UITEST-TRIGGER") {
            Text(text.isEmpty ? "empty" : text)
                .font(.system(size: 1))
                .opacity(0.01)
                .frame(width: 1, height: 1)
                .accessibilityIdentifier("debug.triggerLedger")
                .task {
                    while !Task.isCancelled {
                        let rows = await controller.scheduler.ledgerEntries()
                        text = rows.map { [$0.pushId, $0.madePageAt == nil ? "none" : "made",
                            $0.madePageId.map { String($0.uuidString.prefix(8)) }, $0.isDebug ? "debug" : nil]
                            .compactMap { $0 }.joined(separator: ":") }.joined(separator: ";")
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
        }
    }
}
#endif
