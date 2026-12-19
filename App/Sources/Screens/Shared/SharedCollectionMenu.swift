import MiraNoteKit
import SwiftUI

/// The shared collection's menu (design.md 3, Q5, 1.7): Invite for the
/// owner and editors, Rename for the owner; Leave for everyone (the
/// owner's goes through a new owner, ios #321); Delete for everyone for
/// the owner.
struct SharedCollectionMenu: View {
    let collection: SharedCollection

    @State private var invites = false
    @State private var renames = false
    @State private var draft = ""
    @State private var leaves = false
    @State private var ownerLeaves = false
    @State private var deletes = false
    /// What the owner chose in the leave sheet, done once it has gone.
    @State private var choice: SharedOwnerLeaveSheet.Choice?

    private var isOwner: Bool { collection.role == .owner }
    private var engine: SharingEngine? { SharedCollections.engine }

    var body: some View {
        Menu {
            if collection.role.canAdd {
                Button { invites = true } label: { Label("Invite", systemImage: "person.badge.plus") }
                    .accessibilityIdentifier("shared.menu.invite")
            }
            if isOwner {
                Button {
                    draft = collection.title
                    renames = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                .accessibilityIdentifier("shared.menu.rename")
            }
            if collection.role.canAdd { Divider() }
            Button(role: isOwner ? nil : .destructive) {
                if isOwner { ownerLeaves = true } else { leaves = true }
            } label: {
                Label("Leave", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .accessibilityIdentifier("shared.menu.leave")
            if isOwner {
                Button(role: .destructive) { deletes = true } label: {
                    Label("Delete for everyone", systemImage: "trash")
                }
                .accessibilityIdentifier("shared.menu.delete")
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
        .sheet(isPresented: $ownerLeaves, onDismiss: chosen) {
            SharedOwnerLeaveSheet(collection: collection) { choice = $0 }
        }
        .alert("Rename", isPresented: $renames) {
            TextField("Name", text: $draft)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .accessibilityIdentifier("shared.rename.field")
            Button("Cancel", role: .cancel) {}
            Button("Save") { try? engine?.rename(collection.id, to: draft) }
                .disabled(SharedNaming.title(draft) == nil)
                .accessibilityIdentifier("shared.rename.save")
        }
        .alert(String(appCopy: "Leave \(collection.title)?"), isPresented: $leaves) {
            Button("Cancel", role: .cancel) {}
            Button("Leave", role: .destructive) { try? engine?.leave(collection.id) }
        } message: {
            Text(SharedConfirmText.leaving(collection))
        }
        .sharedDeleteCollectionAlert(collection, isPresented: $deletes)
    }

    /// The owner's choice in the leave sheet, once it has gone.
    private func chosen() {
        switch choice {
        case .handOver(let userID): try? engine?.leave(collection.id, handingOverTo: userID)
        case .delete: try? engine?.deleteCollection(collection.id)
        case nil: break
        }
        choice = nil
    }
}

/// The confirms of ios #321 (design.md 1.7): what leaves, and that the
/// writer's own collections (the journal) are not touched. v0 has no
/// pages made together (ios #239), so none of them is counted.
@MainActor
enum SharedConfirmText {
    /// "Your 4 pages will be removed from Lisbon. Your own collections are
    /// not touched." With pages made together (design.md 1.7, ios #340):
    /// "Your 4 pages will be removed from Lisbon. What you added to 2 pages
    /// made together will be removed too. Your own collections are not
    /// touched."
    static func leaving(_ collection: SharedCollection) -> String {
        let me = SharedCollections.me
        let count = me.map { collection.ownPageCount(of: $0) } ?? 0
        let together = me.map { collection.togetherPageCount(of: $0) } ?? 0
        let title = collection.title
        let untouched = String(appCopy: "Your own collections are not touched.")
        guard together > 0 else {
            guard count > 0 else { return untouched }
            return String(appCopy: """
                Your \(count) pages will be removed from \(title). Your own collections are not touched.
                """)
        }
        guard count > 0 else {
            let added = String(appCopy: """
                What you added to \(together) pages made together will be removed from \(title).
                """)
            return added + " " + untouched
        }
        return [String(appCopy: "Your \(count) pages will be removed from \(title)."),
                String(appCopy: "What you added to \(together) pages made together will be removed too."),
                untouched].joined(separator: " ")
    }

    /// "Ann's 3 pages will be removed from Lisbon.", and what they added
    /// to pages made together (ios #340); nil without either.
    static func removing(_ member: SharedMember, from collection: SharedCollection) -> String? {
        let count = collection.ownPageCount(of: member.userID)
        let together = collection.togetherPageCount(of: member.userID)
        let name = SharedNames.first(member.userID, in: collection), title = collection.title
        switch (count > 0, together > 0) {
        case (false, false):
            return nil
        case (true, false):
            return String(appCopy: "\(count) pages of \(name) will be removed from \(title).")
        case (false, true):
            return String(appCopy: """
                What \(name) added to \(together) pages made together will be removed from \(title).
                """)
        case (true, true):
            return String(appCopy: "\(count) pages of \(name) will be removed from \(title).") + " "
                + String(appCopy: "What \(name) added to \(together) pages made together will be removed too.")
        }
    }

    /// "Delete for everyone?", the page's confirm; "Delete Sintra for
    /// everyone?" for a page made together that others added to (ios #345).
    static func deleteTitle(_ page: SharedPage?, in collection: SharedCollection?) -> String {
        guard let page, let collection, !othersAdding(to: page, in: collection).isEmpty,
              !page.doc.memory.title.isEmpty else { return String(appCopy: "Delete for everyone?") }
        return String(appCopy: "Delete \(page.doc.memory.title) for everyone?")
    }

    /// Delete for everyone, on a page (design.md 1.7, 1.8): the writer's
    /// copy keeps its original; a page made here ("+") has none; someone
    /// else's journal is never touched. A page made together that others
    /// added to: "What Ann and Sam added to it goes too." (ios #345).
    static func deleting(_ page: SharedPage, in collection: SharedCollection) -> String {
        let others = othersAdding(to: page, in: collection)
        if !others.isEmpty {
            return String(appCopy: "What \(SharedNames.joined(others)) added to it goes too.")
        }
        guard page.author == SharedCollections.me else {
            let name = SharedNames.first(page.author, in: collection)
            return String(appCopy: "\(name)'s own collections are not touched.")
        }
        let isCopy = SharedCollections.engine?.library.origins.values
            .contains { $0.contains { $0.collectionID == collection.id && $0.pageID == page.id } } ?? false
        if isCopy { return String(appCopy: "The original stays in your own collections.") }
        let title = collection.title
        return String(appCopy: "It was made in \(title), so it will be gone everywhere.")
    }

    /// The first names of the others who added to a page made together,
    /// in the order of their first element: not the writer, nor anyone
    /// they blocked (as its "Made by" line).
    private static func othersAdding(to page: SharedPage, in collection: SharedCollection) -> [String] {
        guard page.mode == .together else { return [] }
        let blocked = SharedCollections.blockedUserIDs
        return page.authorIDs.filter { $0 != SharedCollections.me && !blocked.contains($0) }
            .map { SharedNames.first($0, in: collection) }
    }
}

extension View {
    /// "Delete Lisbon for everyone?" (design.md 1.7), the owner's.
    func sharedDeleteCollectionAlert(_ collection: SharedCollection, isPresented: Binding<Bool>,
                                     onDelete: (() -> Void)? = nil) -> some View {
        alert(String(appCopy: "Delete \(collection.title) for everyone?"), isPresented: isPresented) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let onDelete { onDelete() } else { try? SharedCollections.engine?.deleteCollection(collection.id) }
            }
        } message: {
            Text("Members keep the pages in their own collections.")
        }
    }
}
