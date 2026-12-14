#if DEBUG
import MiraNoteKit
import UIKit

/// -UITEST `-SHARED-LINKS` (ios #318): share links on the in-memory
/// server, each named for what it opens (`token(_:)` pads the name to a
/// real token's 43 characters). The writer is in none of these but
/// Sintra, and has a name there unless `-SHARED-NO-NAME`.
/// `-SHARED-SUSPENDED`: the writer's sharing is suspended.
/// `-SHARED-LINK-OFFLINE`: the first preview finds no network.
/// `-SHARED-JOIN-LIMIT`: the first join answers 409 `collection_limit`.
/// `-SHARED-JOIN-RATE`: the first join answers 429.
@MainActor
enum UITestSharedLinks {
    static func token(_ name: String) -> String {
        name + String(repeating: "_", count: SharedLinkToken.length - name.count)
    }

    static func seed(_ api: FakeSharingAPI, arguments: [String]) {
        let ann = UITestSharedStory.ann
        let sam = UITestSharedStory.sam
        api.serverSetName("Ann Lee", for: ann)
        api.serverSetName("Sam Park", for: sam)
        if !arguments.contains("-SHARED-NO-NAME") { api.serverSetName("Mia Chen", for: api.me) }
        api.suspended = arguments.contains("-SHARED-SUSPENDED")
        if arguments.contains("-SHARED-LINK-OFFLINE") { api.failures["GET link"] = [.network(.offline)] }
        if arguments.contains("-SHARED-JOIN-LIMIT") {
            api.failures["POST join"] = [.refused(status: 409, reason: .collectionLimit, detail: nil)]
        }
        if arguments.contains("-SHARED-JOIN-RATE") { api.failures["POST join"] = [.rateLimited(retryAfter: 30)] }

        // Porto: Ann's, with Sam, and two pages; the newest one's snapshot
        // is the cover.
        let porto = collection("Porto", owner: ann, members: [sam: .editor], in: api)
        save("Ribeira", color: UIColor(red: 0.85, green: 0.55, blue: 0.35, alpha: 1), in: porto, api: api)
        save("Tram 28", color: UIColor(red: 0.95, green: 0.78, blue: 0.25, alpha: 1), in: porto, api: api)
        api.serverLink(token("porto_editor"), to: porto, role: .editor)
        api.serverLink(token("porto_viewer"), to: porto, role: .viewer)
        api.serverLink(token("porto_expired"), to: porto, role: .editor, expiresAt: Date().addingTimeInterval(-3600))
        api.serverLink(token("porto_reset"), to: porto, role: .viewer, revoked: true)

        let gone = collection("Old trip", owner: ann, in: api)
        api.serverLink(token("deleted"), to: gone, role: .editor)
        api.serverDeleteCollection(gone)

        let faro = collection("Faro", owner: ann, members: [api.me: .editor], in: api)
        api.serverBar(api.me, from: faro)
        api.serverLink(token("faro_editor"), to: faro, role: .editor)

        let others = Dictionary(uniqueKeysWithValues: (1...9).map { ("member-\($0)", SharedRole.viewer) })
        let braga = collection("Braga", owner: ann, members: others, in: api)
        api.serverLink(token("braga_editor"), to: braga, role: .editor)

        let sintra = collection("Sintra", owner: ann, members: [api.me: .editor], in: api)
        api.serverLink(token("sintra_viewer"), to: sintra, role: .viewer)

        // An owner who never set a name.
        let evora = collection("Evora", owner: "00000000-0000-4000-8000-0000000000c3", in: api)
        api.serverLink(token("evora_viewer"), to: evora, role: .viewer)
    }

    private static func collection(_ title: String, owner: String, members: [String: SharedRole] = [:],
                                   in api: FakeSharingAPI) -> UUID {
        let id = UUID()
        api.serverCreate(id, title: title, owner: owner, members: members.merging([owner: .owner]) { $1 })
        return id
    }

    private static func save(_ title: String, color: UIColor, in collection: UUID, api: FakeSharingAPI) {
        let snapshot = UUID()
        api.serverStore(asset: snapshot, data: UIGraphicsImageRenderer(size: CGSize(width: 390, height: 280))
            .pngData { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 390, height: 280))
            })
        let memory = Memory(title: title)
        api.serverSave(page: SharedPageChange(id: UUID(), seq: 0, mode: .own, authorID: UITestSharedStory.ann,
                                              version: 1, doc: SharedPageDoc(memory: memory),
                                              snapshotAssetID: snapshot), in: collection)
    }
}
#endif
