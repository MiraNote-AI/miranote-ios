import MiraNoteKit
import Network
import SwiftUI

/// Shared collections (ios #316, #319): the app's one `SharingEngine`,
/// made only in a build that offers sign-in (`Account.isOffered`).
/// Without it, Home and every screen are as before. While the account is
/// in no shared collection the engine makes no call at all; sign-out and
/// Delete account wipe it (`Account.onAccountChange`).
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

    /// The signed-in writer, whose pages read "Added by you".
    static var me: String? { Account.shared.userID }

    /// "Share to..." picked a shared collection for a saved journal page
    /// (ios #317). SEAM for IOS-5 (#320): copy the page in here -- its
    /// files into `Shared/media`, `engine.savePage(_:newFiles:in:)`, and
    /// its `SharedOrigin` -- and open the collection. v0 copies nothing.
    static func addPage(_ memory: Memory, to collectionID: UUID) {
        #if DEBUG
        let title = engine?.library.collection(collectionID)?.title ?? ""
        UITestShareToLog.shared.last = "\(memory.title) -> \(title)"
        #endif
    }

    /// People whose content this phone hides (design.md 11). SEAM: nobody
    /// yet. The sync is to list them as `blocked_user_ids` (API-4, api
    /// #176) once blocking exists (API-6, api #178); neither the sync
    /// answer nor the store carries them today. Fill this from there.
    static var blockedUserIDs: Set<String> { [] }

    /// Online: a shared collection says when it shows only what is on
    /// this phone, and a page waiting to upload says it waits for the
    /// network. -UITEST: `-SHARED-OFFLINE` reads as offline.
    static var online: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-SHARED-OFFLINE") { return false }
        #endif
        return network.online
    }

    private static let network = SharedNetwork()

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
    /// -UITEST: an in-memory server, and the app's own `Documents/Shared`
    /// emptied at launch, so nothing leaves the process, no run sees an
    /// earlier one's, and the reader finds files where the app does.
    /// `-SHARED-SEED`: the account owns one collection on that server,
    /// pulled at launch. `-SHARED-STORY`: ios #319's (`UITestSharedStory`).
    /// `-SHARED-LINKS`: ios #318's share links (`UITestSharedLinks`).
    private static func uiTestEngine(_ account: Account) -> SharingEngine {
        let store = SharedStore()
        store.wipe()
        let api = FakeSharingAPI()
        let engine = SharingEngine(store: store, api: api, accountID: { account.userID }, unmetered: { false })
        engine.attach(to: account)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-SHARED-STORY") {
            UITestSharedStory.tell(engine: engine, store: store, api: api)
        } else if arguments.contains("-SHARED-SEED") {
            seed(api, role: arguments.firstIndex(of: "-SHARED-SEED-ROLE")
                .flatMap { arguments.indices.contains($0 + 1) ? SharedRole(rawValue: arguments[$0 + 1]) : nil })
            Task { await engine.pull(.joined) }
        } else if arguments.contains("-SHARED-LINKS") {
            UITestSharedLinks.seed(api, arguments: arguments)
            Task { await engine.pull(.joined) }
        }
        return engine
    }

    /// `-SHARED-SEED`: "Lisbon", the account's own; with `-SHARED-SEED-ROLE
    /// editor|viewer`, Ann's, with the account in it in that role (ios #317).
    private static func seed(_ api: FakeSharingAPI, role: SharedRole?) {
        guard let role, role != .owner else {
            api.serverCreate(UUID(), title: "Lisbon", owner: api.me, members: [api.me: .owner])
            return
        }
        api.serverSetName("Ann Lee", for: UITestSharedStory.ann)
        api.serverCreate(UUID(), title: "Lisbon", owner: UITestSharedStory.ann,
                         members: [UITestSharedStory.ann: .owner, api.me: role])
    }
    #endif
}

#if DEBUG
/// -UITEST: the last page "Share to..." handed over, for a test to read
/// on Home (`debug.shareTo`) until IOS-5 copies pages.
@MainActor
@Observable
final class UITestShareToLog {
    static let shared = UITestShareToLog()
    var last = ""
}
#endif

/// Whether the phone is online, and on Wi-Fi or wired outside Low Data
/// Mode: where every shared file may come down, not only snapshots and
/// the pages opened.
@MainActor
@Observable
private final class SharedNetwork {
    private(set) var online = true
    private(set) var unmetered = false
    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let free = online && !path.isExpensive && !path.isConstrained
            Task { @MainActor in
                self?.online = online
                self?.unmetered = free
            }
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
            Text(verbatim: UITestShareToLog.shared.last)
                .font(.system(size: 1))
                .opacity(0.01)
                .frame(width: 1, height: 1)
                .accessibilityIdentifier("debug.shareTo")
        }
    }
}
#endif
