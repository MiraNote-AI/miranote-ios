import MiraNoteKit
import SwiftUI

@main
struct MiraNoteApp: App {
    init() {
        // The photo trigger's push shows as a banner even with the app open.
        TriggerNotificationPresenter.shared.install()
        // The "How Mira uses AI" sheet, before the first AI action (#151).
        AIConsentPresenter.install(.shared)
        // Sign in with Apple right after it, at the first server-AI action
        // (api #95).
        SignInPresenter.install(.shared, consent: .shared)
        // Shared collections (ios #316), in a build that offers sign-in:
        // nothing on screen yet, and no call while in none.
        SharedCollections.install()
        // MiraNote Plus: the paywall when a free allowance runs out (api #95).
        PaywallPresenter.install(.shared, consent: .shared)
        // The detail sentence's Chinese serif is fetched once the install
        // gates say the trigger can show (TriggerController.resolveGates).
        // The repeat-theme background task: iOS wants its handler before
        // the app finishes launching.
        TriggerController.registerBackgroundThemes()
        // Photos a chat sent before the app was killed: no chat comes back
        // to them (#293). Before any chat of this launch sends one.
        MiraChatView.forgetPhotosLeftBehind()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.services, Self.services)
                // Share links in either form wait for Home (ios #318).
                .onOpenURL { SharedLinkInbox.shared.open($0) }
        }
    }

    /// UI tests run against offline mocks so they never depend on a live
    /// backend; everything else uses the live wiring.
    private static var services: ServiceContainer {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") { return .mock }
        #endif
        return .live
    }
}

/// App root. In DEBUG a launch argument (`-MIRANOTE_SCREEN <id>`) or the
/// matching environment variable pins a single Flow 7 scene so the QA harness
/// can snapshot each one deterministically; otherwise the app opens on Home.
struct RootView: View {
    var body: some View {
        content
            // Settings > Language, applied live: `Text` looks its key up in
            // this locale, and dates and numbers format in it.
            .environment(\.locale, AppSettings.shared.language.locale)
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if let scene = Self.requestedScene {
            if scene == .chat, Self.chatLive {
                MiraChatView(
                    service: ServiceContainer.live.chat,
                    transcription: ServiceContainer.live.voiceTranscription,
                    studio: ServiceContainer.live.imageStudio,
                    recorderFactory: { AudioRecorder() },
                    seed: "Sunny afternoon, tiny noodle shop by the bridge"
                )
            } else {
                scene.view
            }
        } else {
            HomeFlow()
        }
        #else
        HomeFlow()
        #endif
    }

    #if DEBUG
    private static var requestedScene: FlowScene? {
        let env = ProcessInfo.processInfo.environment["MIRANOTE_SCREEN"]
        let defaults = UserDefaults.standard.string(forKey: "MIRANOTE_SCREEN")
        guard let raw = env ?? defaults else { return nil }
        return FlowScene(rawValue: raw)
    }

    /// When set, the `chat` catalog scene talks to the live `:8003` backend
    /// instead of the mock -- for eyeballing real replies.
    static var chatLive: Bool {
        ProcessInfo.processInfo.environment["MIRANOTE_CHAT_LIVE"] != nil
            || UserDefaults.standard.bool(forKey: "MIRANOTE_CHAT_LIVE")
    }
    #endif
}
