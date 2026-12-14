import MiraNoteKit
import Network
import SwiftUI

/// Shared collections (ios #316): the app's one `SharingEngine`, made only
/// in a build that offers sign-in (`Account.isOffered`). Nothing is on
/// screen yet (IOS-2 and IOS-4). While the account is in no shared
/// collection the engine makes no call at all; sign-out and Delete
/// account wipe it (`Account.onAccountChange`).
@MainActor
enum SharedCollections {
    static let engine: SharingEngine? = make()

    /// Makes the engine at launch, so a library left by another account
    /// goes before anything reads it.
    static func install() {
        _ = engine
    }

    /// The app came to the front, or Home appeared (at most every 30 s).
    static func pull(_ reason: SharingEngine.PullReason) {
        guard let engine else { return }
        Task { await engine.pull(reason) }
    }

    private static let network = UnmeteredNetwork()

    private static func make() -> SharingEngine? {
        guard Account.isOffered else { return nil }
        let account = Account.shared
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") { return uiTestEngine(account) }
        #endif
        let engine = SharingEngine(store: SharedStore(), api: LiveSharingAPI(), accountID: { account.userID },
                                   unmetered: { network.unmetered })
        engine.attach(to: account)
        return engine
    }

    #if DEBUG
    /// -UITEST: an in-memory server and a store of this run's own, so
    /// nothing leaves the process. `-SHARED-SEED`: the account owns one
    /// collection on that server, pulled at launch.
    private static func uiTestEngine(_ account: Account) -> SharingEngine {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("uitest-shared-\(ProcessInfo.processInfo.processIdentifier)")
            .appendingPathComponent("Shared", isDirectory: true)
        let api = FakeSharingAPI()
        let engine = SharingEngine(store: SharedStore(directory: folder), api: api,
                                   accountID: { account.userID }, unmetered: { false })
        engine.attach(to: account)
        if ProcessInfo.processInfo.arguments.contains("-SHARED-SEED") {
            api.serverCreate(UUID(), title: "Lisbon", owner: api.me, members: [api.me: .owner])
            Task { await engine.pull(.joined) }
        }
        return engine
    }
    #endif
}

/// Wi-Fi or wired, outside Low Data Mode: where every shared file may come
/// down, not only snapshots and the pages opened.
@MainActor
private final class UnmeteredNetwork {
    private(set) var unmetered = false
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let free = path.status == .satisfied && !path.isExpensive && !path.isConstrained
            Task { @MainActor in self?.unmetered = free }
        }
        monitor.start(queue: DispatchQueue(label: "ai.miranote.shared.network"))
    }
}

extension View {
    /// Home's pulls (design.md 5.1): when the app comes to the front, and
    /// when Home appears (`onHome` turns true, and at launch).
    func sharedCollectionsPulls(onHome: Bool) -> some View {
        modifier(SharedCollectionsPulls(onHome: onHome))
    }
}

private struct SharedCollectionsPulls: ViewModifier {
    let onHome: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { SharedCollections.pull(.foreground) }
            }
            .onChange(of: onHome) { _, home in
                if home { SharedCollections.pull(.home) }
            }
            .task { SharedCollections.pull(.home) }
            #if DEBUG
            .background { SharedCollectionsProbe() }
            #endif
    }
}

#if DEBUG
/// -UITEST only: how many shared collections this phone holds, for a test
/// to see sign-out and Delete account wipe them.
struct SharedCollectionsProbe: View {
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            Text(verbatim: String(SharedCollections.engine?.library.collections.count ?? -1))
                .font(.system(size: 1))
                .opacity(0.01)
                .frame(width: 1, height: 1)
                .accessibilityIdentifier("debug.sharedCollections")
        }
    }
}
#endif
