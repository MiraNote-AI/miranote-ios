import MiraNoteKit
import SwiftUI

/// The members entry (design.md 1.5): each member's name, role, the pages
/// they added and the day they joined (when the server says). Everyone can
/// report or block each other member (ios #322, design.md 11); the owner
/// also changes roles, removes people and hands the collection over (ios
/// #321, design.md 1.7), which nobody else sees.
struct SharedMembersSheet: View {
    let collectionID: UUID

    @State private var removing: SharedMember?
    @State private var handingTo: SharedMember?
    @State private var reporting: SharedReportSubject?
    @State private var blocking: SharedBlockTarget?
    /// Being blocked now: their menu waits.
    @State private var busy: String?

    private var engine: SharingEngine? { SharedCollections.engine }
    private var collection: SharedCollection? { engine?.library.collection(collectionID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Members")
                .font(.miraPageTitle)
                .foregroundStyle(Palette.ink)
                .padding(.bottom, 4)
                // Here, not on the sheet: there it would replace the rows' own.
                .accessibilityIdentifier("shared.members.sheet")
            if let collection {
                ForEach(Self.ordered(collection.members)) { member in
                    row(member, in: collection)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
        .presentationDetents([.medium, .large])
        // A system sheet: light whatever the theme, as the journal's.
        .preferredColorScheme(.light)
        .alert(removing.map { String(appCopy: "Remove \(name($0))?") } ?? "",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                if let removing { try? engine?.removeMember(removing.userID, from: collectionID) }
            }
        } message: {
            if let removing, let collection, let text = SharedConfirmText.removing(removing, from: collection) {
                Text(text)
            }
        }
        .alert(handingTo.map { String(appCopy: "Make \(name($0)) the owner?") } ?? "",
               isPresented: Binding(get: { handingTo != nil }, set: { if !$0 { handingTo = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Make owner") {
                if let handingTo { try? engine?.makeOwner(handingTo.userID, of: collectionID) }
            }
        } message: {
            Text("You become an editor.")
        }
        .sheet(item: $reporting) { SharedReportSheet(subject: $0) }
        .sharedBlockConfirm($blocking, busy: $busy)
    }

    private func name(_ member: SharedMember) -> String {
        collection.map { SharedNames.first(member.userID, in: $0) } ?? String(appCopy: "A member")
    }

    /// Another member's menu: the owner's actions (Make viewer or Make
    /// editor, Make owner for editors, Remove), then Report and Block for
    /// everyone.
    @ViewBuilder private func actions(_ member: SharedMember, in collection: SharedCollection) -> some View {
        if busy == member.userID {
            ProgressView()
                .frame(width: 34, height: 34)
                .accessibilityIdentifier("shared.member.busy")
        } else if Self.hasMenu(member) {
            let first = SharedPeople.firstName(name(member))
            Menu {
                if Self.manages(member, in: collection) { ownerActions(member) }
                Button { reporting = .member(member, in: collection) } label: {
                    Label("Report", systemImage: "flag")
                }
                .accessibilityIdentifier("shared.member.report")
                if let target = SharedReportSubject.member(member, in: collection).blockTarget {
                    Button(role: .destructive) { blocking = target } label: {
                        Label("Block \(target.name)", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("shared.member.block")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 34, height: 34)
                    .background(Circle().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline))
                    .minimumHitTarget()
            }
            .accessibilityLabel("More")
            .accessibilityIdentifier("shared.member.\(first).menu")
        }
    }

    /// The owner's actions on another member (ios #321).
    @ViewBuilder private func ownerActions(_ member: SharedMember) -> some View {
        Button {
            try? engine?.setRole(member.role == .editor ? .viewer : .editor, of: member.userID,
                                 in: collectionID)
        } label: {
            if member.role == .editor {
                Label("Make viewer", systemImage: "eye")
            } else {
                Label("Make editor", systemImage: "square.and.pencil")
            }
        }
        .accessibilityIdentifier("shared.member.role")
        if member.role == .editor {
            Button { handingTo = member } label: { Label("Make owner", systemImage: "crown") }
                .accessibilityIdentifier("shared.member.owner")
        }
        Button(role: .destructive) { removing = member } label: {
            Label("Remove", systemImage: "person.badge.minus")
        }
        .accessibilityIdentifier("shared.member.remove")
        Divider()
    }

    private func row(_ member: SharedMember, in collection: SharedCollection) -> some View {
        let isMe = member.userID == SharedCollections.me
        let name = collection.name(of: member.userID) ?? (isMe ? String(appCopy: "You") : String(appCopy: "A member"))
        let blocked = SharedCollections.blockedUserIDs.contains(member.userID)
        let pages = collection.pageCount(of: member.userID, hiding: SharedCollections.blockedUserIDs)
        return HStack(alignment: .top, spacing: 12) {
            Text(verbatim: SharedPeople.initial(name))
                .font(Sans.font(size: 15, weight: 700, scaled: false))
                .foregroundStyle(Palette.onInk)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Palette.forest))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: isMe && collection.name(of: member.userID) != nil
                     ? String(appCopy: "\(name) (you)") : name)
                    .font(Sans.font(size: 16, weight: 600))
                    .foregroundStyle(Palette.ink)
                Text(verbatim: details(member, pages: pages, blocked: blocked))
                    .font(.miraCaption)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shared.member.\(SharedPeople.firstName(name))")
        .frame(maxWidth: .infinity, alignment: .leading)
        // Room for the "..." so a long name or line wraps before it.
        .padding(.trailing, Self.hasMenu(member) ? 48 : 0)
        .overlay(alignment: .trailing) { actions(member, in: collection) }
    }

    /// Every row but the writer's own has a menu (Report and Block, ios #322).
    private static func hasMenu(_ member: SharedMember) -> Bool {
        member.userID != SharedCollections.me
    }

    /// The owner has actions on every other member's row.
    private static func manages(_ member: SharedMember, in collection: SharedCollection) -> Bool {
        collection.role == .owner && member.userID != SharedCollections.me && member.role != .owner
    }

    /// "Owner, 3 pages, Joined Dec 9", parted by middle dots; "Blocked"
    /// after someone the writer blocked.
    private func details(_ member: SharedMember, pages: Int, blocked: Bool) -> String {
        var parts = [Self.role(member.role), String(appCopy: "\(pages) pages")]
        if let joined = member.joinedAt {
            let day = AppDateFormat.string(from: joined, template: "MMMd")
            parts.append(String(appCopy: "Joined \(day)"))
        }
        if blocked { parts.append(String(appCopy: "Blocked")) }
        return parts.joined(separator: " \u{00B7} ")
    }

    static func role(_ role: SharedRole) -> String {
        switch role {
        case .owner: return String(appCopy: "Owner")
        case .editor: return String(appCopy: "Editor")
        case .viewer: return String(appCopy: "Viewer")
        }
    }

    /// The owner first, then by the day they joined.
    static func ordered(_ members: [SharedMember]) -> [SharedMember] {
        members.sorted {
            if ($0.role == .owner) != ($1.role == .owner) { return $0.role == .owner }
            return ($0.joinedAt ?? .distantFuture, $0.userID) < ($1.joinedAt ?? .distantFuture, $1.userID)
        }
    }
}
