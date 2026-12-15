import MiraNoteKit
import SwiftUI

/// The owner's Leave (design.md 1.7, 9.2; ios #321): choose a new owner
/// among the editors, then leave; or delete the collection for everyone.
/// With no editor, "Choose a new owner" is off and says why. The choice is
/// done by the menu once this sheet has gone (`onChoice`).
struct SharedOwnerLeaveSheet: View {
    enum Choice: Equatable {
        case handOver(String)
        case delete
    }

    let collection: SharedCollection
    let onChoice: (Choice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var handingTo: SharedMember?
    @State private var deletes = false

    private var editors: [SharedMember] {
        SharedMembersSheet.ordered(collection.members).filter { $0.role == .editor }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Leave \(collection.title)")
                .font(.miraPageTitle)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shared.leave.title")
            Text("You own \(collection.title). Choose a new owner before you leave, or delete it for everyone.")
                .font(Sans.font(size: 15, weight: 500))
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation { choosing.toggle() } } label: {
                    Text("Choose a new owner").frame(maxWidth: .infinity)
                }
                // Dimmed when off (PrimaryPill shows it).
                .buttonStyle(PrimaryPill())
                .disabled(editors.isEmpty)
                .accessibilityIdentifier("shared.leave.chooseOwner")
                if editors.isEmpty {
                    Text("Make someone an editor first.")
                        .font(.miraCaption)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityIdentifier("shared.leave.noEditor")
                } else if choosing {
                    ForEach(editors) { row($0) }
                }
            }
            Button(role: .destructive) { deletes = true } label: {
                Text("Delete for everyone")
                    .font(.miraPill)
                    .foregroundStyle(Self.red)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule().strokeBorder(Self.red.opacity(0.5), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shared.leave.delete")
            Button { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                .buttonStyle(SoftPill())
                .accessibilityIdentifier("shared.leave.cancel")
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
        .presentationDetents([.medium, .large])
        // A system sheet: light whatever the theme, as the journal's.
        .preferredColorScheme(.light)
        .alert(handingTo.map { String(appCopy: "Make \(name($0)) the owner and leave?") } ?? "",
               isPresented: Binding(get: { handingTo != nil }, set: { if !$0 { handingTo = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Leave", role: .destructive) {
                if let handingTo { choose(.handOver(handingTo.userID)) }
            }
        } message: {
            if let handingTo {
                Text(String(appCopy: "\(name(handingTo)) becomes the owner.")) + Text(verbatim: " ")
                    + Text(SharedConfirmText.leaving(collection))
            }
        }
        .sharedDeleteCollectionAlert(collection, isPresented: $deletes) { choose(.delete) }
    }

    /// An editor who can take the collection over.
    private func row(_ member: SharedMember) -> some View {
        Button { handingTo = member } label: {
            HStack(spacing: 12) {
                Text(verbatim: SharedPeople.initial(name(member)))
                    .font(Sans.font(size: 15, weight: 700, scaled: false))
                    .foregroundStyle(Palette.onInk)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Palette.forest))
                Text(verbatim: name(member))
                    .font(Sans.font(size: 16, weight: 600))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
            .contentShape(Rectangle())
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shared.leave.owner.\(SharedPeople.firstName(name(member)))")
    }

    /// The refused card's red (ios #319), for what cannot be undone.
    static let red = Color(hex: 0xC4382F)

    private func name(_ member: SharedMember) -> String {
        SharedNames.first(member.userID, in: collection)
    }

    private func choose(_ choice: Choice) {
        onChoice(choice)
        dismiss()
    }
}
