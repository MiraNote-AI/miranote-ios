import MiraNoteKit
import SwiftUI

/// A shared collection on the navigation path (ios #319).
struct SharedCollectionRoute: Hashable {
    let id: UUID
}

/// A shared page in the reader.
struct SharedPageRoute: Hashable {
    let collectionID: UUID
    let pageID: UUID
}

/// Home's shared collections (design.md 0.1, 1.5): after the journal's,
/// the same tile with the people mark, and the "New" dot while a page
/// changed since it was last opened. Nothing without the engine
/// (`Account.isOffered`): Home is then as before.
struct SharedHomeCards: View {
    /// The journal's tile count: the card colors cycle on from there.
    let after: Int
    /// A cover is over Home: the tiles' pictures draw nothing new.
    let paused: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        if let engine = SharedCollections.engine {
            let blocked = SharedCollections.blockedUserIDs
            ForEach(Array(engine.library.collections.enumerated()), id: \.element.id) { index, collection in
                let isNew = collection.hasNew(hiding: blocked)
                let pages = collection.visiblePages(hiding: blocked)
                let newest = pages.max { $0.doc.memory.memoryDate < $1.doc.memory.memoryDate }
                NavigationLink(value: SharedCollectionRoute(id: collection.id)) {
                    HomeTile(title: collection.title, pageCount: pages.count,
                             newest: newest?.memory(hiding: blocked), style: theme.card(after + index),
                             paused: paused, shared: true, isNew: isNew)
                        .equatable()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collection.title)
                .accessibilityValue(isNew ? Text("Shared, new pages") : Text("Shared"))
                .accessibilityIdentifier("shared.collection.\(collection.title)")
            }
        }
    }
}

/// "You're no longer in Lisbon" and "Ann deleted Lisbon" (design.md 1.7,
/// 5.3): shown on Home once. They leave the store as soon as Home takes
/// them, and stay on screen until closed or Home goes.
struct SharedRemovalNotices: View {
    @State private var notices: [SharedRemoval] = []
    @Environment(\.theme) private var theme

    var body: some View {
        if let engine = SharedCollections.engine {
            VStack(spacing: 8) {
                ForEach(notices, id: \.collectionID) { notice in
                    row(notice)
                }
            }
            .padding(.bottom, notices.isEmpty ? 0 : 18)
            .task(id: engine.library.removals.count) {
                notices += engine.takeRemovals().filter { new in
                    !notices.contains { $0.collectionID == new.collectionID }
                }
            }
            .modifier(SharedRefusedTitles(engine: engine))
        }
    }

    private func row(_ notice: SharedRemoval) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "person.2.slash")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            Text(Self.text(notice))
                .font(Sans.font(size: 14, weight: 600))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("shared.notice")
            Button {
                withAnimation { notices.removeAll { $0.collectionID == notice.collectionID } }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("shared.notice.close")
        }
        .foregroundStyle(theme.ink)
        .padding(.leading, 14)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 16).fill(theme.promptFill))
    }

    static func text(_ notice: SharedRemoval) -> String {
        switch notice.why {
        case .deleted:
            if let owner = notice.ownerName {
                let name = SharedPeople.firstName(owner)
                return String(appCopy: "\(name) deleted \(notice.title)")
            }
            return String(appCopy: "\(notice.title) was deleted")
        case .removed, .left:
            return String(appCopy: "You're no longer in \(notice.title)")
        }
    }
}

/// A collection change the server refused for good: a create or rename
/// (ios #317), a leave, delete, role change, removal or handover (ios
/// #321). Home says why, then gives it up: a collection never made leaves
/// the phone, anything else takes the server's word back.
private struct SharedRefusedTitles: ViewModifier {
    let engine: SharingEngine
    /// Answered: not shown again while it is being given up.
    @State private var answered: UUID?

    func body(content: Content) -> some View {
        let refused = engine.refusedChanges.first { $0.id != answered }
        content.alert(refused.map(title) ?? "", isPresented: Binding(get: { refused != nil }, set: { _ in })) {
            Button("OK") {
                guard let refused else { return }
                answered = refused.id
                Task { await engine.giveUp(refused.id) }
            }
        } message: {
            if let refused, let failure = refused.failure {
                let problem = Text(problem(refused, failure))
                // A refused create takes the copies added to it; their
                // originals are still in the journal (ios #320).
                if case .createCollection = refused.kind,
                   let id = refused.collectionID, engine.library.collection(id)?.pages.isEmpty == false {
                    problem + Text(verbatim: " ") + Text("The pages you added stay in your own collections.")
                } else {
                    problem
                }
            }
        }
    }

    private func title(_ operation: OutboxOperation) -> String {
        let collection = operation.collectionID.flatMap(engine.library.collection)
        let name = { (userID: String) in
            collection.map { SharedNames.first(userID, in: $0) } ?? String(appCopy: "A member")
        }
        let place = collection?.title ?? operation.title ?? ""
        switch operation.kind {
        case .createCollection(let title): return String(appCopy: "Couldn't share \(title)")
        case .renameCollection(let title): return String(appCopy: "Couldn't rename to \(title)")
        // A handover queued by the owner's Leave: the collection left already.
        case .leave, .transferOwner where collection == nil: return String(appCopy: "Couldn't leave \(place)")
        case .deleteCollection: return String(appCopy: "Couldn't delete \(place)")
        case .setRole(let userID, _): return String(appCopy: "Couldn't change \(name(userID))'s role")
        case .removeMember(let userID): return String(appCopy: "Couldn't remove \(name(userID))")
        case .transferOwner(let userID): return String(appCopy: "Couldn't make \(name(userID)) the owner")
        default: return ""
        }
    }

    private func problem(_ operation: OutboxOperation, _ failure: SharingFailure) -> String {
        let problem = SharingProblem(failure)
        if case .transferOwner = operation.kind, problem == .collectionLimit {
            return String(appCopy: "The new owner already owns 50 shared collections.")
        }
        return SharedProblemText.text(problem)
    }
}

extension View {
    /// The shared screens on Home's navigation stack: put on its root.
    func sharedCollectionDestinations() -> some View {
        navigationDestination(for: SharedCollectionRoute.self) { route in
            SharedCollectionView(collectionID: route.id)
                .navigationBarHidden(true)
        }
        .navigationDestination(for: SharedPageRoute.self) { route in
            SharedReadingView(collectionID: route.collectionID, pageID: route.pageID)
                .navigationBarHidden(true)
        }
    }
}
