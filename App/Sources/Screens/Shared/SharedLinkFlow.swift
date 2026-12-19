import MiraNoteKit
import SwiftUI

/// Share links (ios #318, design.md 1.2 and 8.5): `.onOpenURL` puts a
/// link's token here, in either form (`https://share.miranote.app/s/...`
/// or `miranote://s/...`), as does Join with a link on Home. It waits
/// until Home is bare, as a tapped photo push does: no cover (an editor,
/// chat, a story) and nothing presented over it. Other URLs are not ours.
@MainActor
@Observable
final class SharedLinkInbox {
    static let shared = SharedLinkInbox()

    /// The token waiting to open.
    var pending: String?

    private init() {
        #if DEBUG
        // -UITEST: `-OPEN-URL <url>` opens a link at launch, the way iOS
        // hands one over.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITEST"), let index = arguments.firstIndex(of: "-OPEN-URL"),
           arguments.indices.contains(index + 1), let url = URL(string: arguments[index + 1]) {
            open(url)
        }
        #endif
    }

    func open(_ url: URL) {
        guard let token = SharedLinkToken.token(in: url) else { return }
        pending = token
    }
}

extension View {
    /// Home's shared collections: the pulls (ios #316) and share links
    /// (ios #318). `coverUp`: a link waits while it is true; `path` is
    /// where a joined collection opens. `onNewPage`: a shared collection's
    /// "+" (ios #320), and whether the page is made together (ios #340).
    func sharedCollections(onHome: Bool, coverUp: Bool, path: Binding<NavigationPath>,
                           onNewPage: @escaping (UUID, _ together: Bool) -> Void) -> some View {
        sharedCollectionsPulls(onHome: onHome)
            .modifier(SharedLinkOpening(coverUp: coverUp, path: path))
            // Where "Share to..." just added a page, and the "+" (ios #320).
            .modifier(SharedCollectionOpening(path: path, onNewPage: onNewPage))
    }
}

/// What decides when a waiting link is looked at: the link, and whether a
/// cover is on screen.
private struct PendingLinkKey: Equatable {
    let token: String?
    let coverUp: Bool
}

/// Opens the waiting link once Home is bare: the join sheet, or, in a
/// build without sharing (`Account.isOffered` false), a short note and
/// nothing else. A joined collection opens on Home's stack after the
/// sheet has gone.
private struct SharedLinkOpening: ViewModifier {
    let coverUp: Bool
    @Binding var path: NavigationPath
    @State private var inbox = SharedLinkInbox.shared
    @State private var join: SharedJoin?
    @State private var joined: UUID?
    @State private var notOffered = false

    func body(content: Content) -> some View {
        content
            .task(id: PendingLinkKey(token: inbox.pending, coverUp: coverUp)) { await openPending() }
            .sheet(item: $join, onDismiss: {
                if let joined { path.append(SharedCollectionRoute(id: joined)) }
                joined = nil
            }, content: { join in
                SharedJoinSheet(join: join) { joined = $0 }
            })
            .alert("Sharing isn't available in this build yet.", isPresented: $notOffered) {
                Button("OK") {}
            }
    }

    private func openPending() async {
        guard let token = inbox.pending, !coverUp else { return }
        // A sheet or an alert on Home holds it too: a sheet asked for under
        // one never shows.
        guard await RootPresentation.waitUntilBare(), !coverUp, inbox.pending == token else { return }
        inbox.pending = nil
        if let engine = SharedCollections.engine {
            join = SharedJoin(token: token, engine: engine)
        } else {
            notOffered = true
        }
    }
}
