#if DEBUG
import MiraNoteKit
import SwiftUI

/// -UITEST seams for editing a page made together (ios #340 part 3), on
/// `-SHARED-STORY`'s in-memory server, where the writer edits "Sintra":
///
/// - `-SHARED-EDIT-SAM-SAVES`: once the editor opens on "Sintra", Sam saves
///   a line and a photo to it on his phone (route 13's checks);
/// - `-SHARED-EDIT-OWNER-DELETES`: once the editor opens on "Sintra", Ann,
///   the owner, deletes it;
/// - `-SHARED-EDIT-SAM-AFTER`: once the writer's save of "Sintra" is on
///   the server, Sam adds a line on top of it;
/// - `-SHARED-EDIT-OTHERS-ADD`: once a page the writer made together is on
///   the server, Ann and Sam each add a line to it (ios #345).
///
/// `SharedEditingProbe` shows whether the server holds the writer's
/// presence row on "Sintra".
@MainActor
enum UITestSharedEditing {
    private static var api: FakeSharingAPI?
    private static var onEditor: (() -> Void)?

    static func apply(_ api: FakeSharingAPI, arguments: [String]) {
        self.api = api
        guard let sintra = UITestSharedStory.sintra else { return }
        let lisbon = UITestSharedStory.lisbon
        if arguments.contains("-SHARED-EDIT-SAM-SAVES") {
            onEditor = { UITestSharedStory.samSavesSintra(api) }
        }
        if arguments.contains("-SHARED-EDIT-OWNER-DELETES") {
            onEditor = { api.serverDelete(page: sintra, in: lisbon) }
        }
        if arguments.contains("-SHARED-EDIT-SAM-AFTER") {
            Task {
                while api.serverPage(sintra, in: lisbon)?.updatedBy != api.me {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                _ = try? api.serverEdit(page: sintra, in: lisbon, by: UITestSharedStory.sam) { memory in
                    memory.items.append(CanvasItem(
                        content: .text(TextBlock(text: "Sam went back for more", pointSize: 24)),
                        position: CGPoint(x: 180, y: 560), size: CGSize(width: 300, height: 60)))
                }
            }
        }
        if arguments.contains("-SHARED-EDIT-OTHERS-ADD") {
            Task { await othersAdd(api, in: lisbon) }
        }
    }

    /// Waits for a page the writer made together to be on the server; then
    /// Ann and Sam each add a line to it on their phones (route 13).
    private static func othersAdd(_ api: FakeSharingAPI, in lisbon: UUID) async {
        while true {
            let made = SharedCollections.engine?.library.collection(lisbon)?.pages.first {
                $0.mode == .together && $0.author == api.me && api.serverPage($0.id, in: lisbon) != nil
            }
            if let page = made?.id {
                let lines = [(UITestSharedStory.ann, "Ann found the tram", CGFloat(420)),
                             (UITestSharedStory.sam, "Sam swam at dusk", CGFloat(500))]
                for (member, words, top) in lines {
                    _ = try? api.serverEdit(page: page, in: lisbon, by: member) { memory in
                        memory.items.append(CanvasItem(content: .text(TextBlock(text: words, pointSize: 24)),
                                                       position: CGPoint(x: 180, y: top),
                                                       size: CGSize(width: 300, height: 60)))
                    }
                }
                return
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    /// The editor opened on a page (`SharedPageEditor`).
    static func editorAppeared(_ pageID: UUID) {
        guard pageID == UITestSharedStory.sintra, let step = onEditor else { return }
        onEditor = nil
        step()
    }

    /// The server holds the writer's "editing" row on "Sintra".
    static var writerEditing: Bool {
        guard let api, let sintra = UITestSharedStory.sintra else { return false }
        return api.serverEditors(of: sintra, in: UITestSharedStory.lisbon).contains(api.me)
    }
}

/// -UITEST only: "editing" while the server holds the writer's presence
/// on "Sintra", else "idle"; looked at twice a second.
struct SharedEditingProbe: View {
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-SHARED-STORY") {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(verbatim: UITestSharedEditing.writerEditing ? "editing" : "idle")
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("debug.sharedPresence")
            }
        }
    }
}
#endif
