import MiraNoteKit
import SwiftUI

/// The shared collection's menu (design.md 3, Q5): Invite for the owner
/// and editors, Rename for the owner. A viewer has neither, so no menu.
struct SharedCollectionMenu: View {
    let collection: SharedCollection

    @State private var invites = false
    @State private var renames = false
    @State private var draft = ""

    private var isOwner: Bool { collection.role == .owner }

    var body: some View {
        if collection.role.canAdd {
            Menu {
                Button { invites = true } label: { Label("Invite", systemImage: "person.badge.plus") }
                    .accessibilityIdentifier("shared.menu.invite")
                if isOwner {
                    Button {
                        draft = collection.title
                        renames = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("shared.menu.rename")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Palette.paper)
                        .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline)))
                    .minimumHitTarget()
            }
            .accessibilityLabel("More")
            .accessibilityIdentifier("shared.menu")
            .sheet(isPresented: $invites) { SharedInviteSheet(collectionID: collection.id) }
            .alert("Rename", isPresented: $renames) {
                TextField("Name", text: $draft)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("shared.rename.field")
                Button("Cancel", role: .cancel) {}
                Button("Save") { try? SharedCollections.engine?.rename(collection.id, to: draft) }
                    .disabled(SharedNaming.title(draft) == nil)
                    .accessibilityIdentifier("shared.rename.save")
            }
        }
    }
}
