import SwiftUI

/// Home's "New collection" tile. Where sharing exists (ios #317) it offers
/// a journal collection or a shared one, and Join with a link (ios #318);
/// without the engine (today's beta builds) it is the plain button it
/// always was.
struct NewCollectionTile<Card: View>: View {
    var onNewJournal: () -> Void
    @ViewBuilder var card: () -> Card

    @State private var creatingShared = false
    @State private var joiningWithLink = false

    var body: some View {
        Group {
            if SharedCollections.engine != nil {
                Menu {
                    Button(action: onNewJournal) { Label("New collection", systemImage: "book.closed") }
                        .accessibilityIdentifier("collection.new.journal")
                    Button { creatingShared = true } label: {
                        Label("New shared collection", systemImage: "person.2")
                    }
                    .accessibilityIdentifier("collection.new.shared")
                    Button { joiningWithLink = true } label: { Label("Join with a link", systemImage: "link") }
                        .accessibilityIdentifier("collection.new.join")
                } label: {
                    card()
                }
                .newSharedCollection(isPresented: $creatingShared)
                .sheet(isPresented: $joiningWithLink) {
                    JoinWithLinkSheet { SharedLinkInbox.shared.pending = $0 }
                }
            } else {
                Button(action: onNewJournal, label: card)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("collection.new")
    }
}
