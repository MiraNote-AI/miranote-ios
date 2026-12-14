import MiraNoteKit
import SwiftUI

/// The members entry (design.md 1.5): each member's name, role, the pages
/// they added and the day they joined (when the server says). Inviting,
/// roles and removing someone come with IOS-2 (#317).
struct SharedMembersSheet: View {
    let collectionID: UUID

    private var collection: SharedCollection? { SharedCollections.engine?.library.collection(collectionID) }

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
    }

    private func row(_ member: SharedMember, in collection: SharedCollection) -> some View {
        let isMe = member.userID == SharedCollections.me
        let name = collection.name(of: member.userID) ?? (isMe ? String(appCopy: "You") : String(appCopy: "A member"))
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
                Text(verbatim: details(member, pages: pages))
                    .font(.miraCaption)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shared.member.\(SharedPeople.firstName(name))")
    }

    /// "Owner, 3 pages, Joined Dec 9", parted by middle dots.
    private func details(_ member: SharedMember, pages: Int) -> String {
        var parts = [Self.role(member.role), String(appCopy: "\(pages) pages")]
        if let joined = member.joinedAt {
            let day = AppDateFormat.string(from: joined, template: "MMMd")
            parts.append(String(appCopy: "Joined \(day)"))
        }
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
