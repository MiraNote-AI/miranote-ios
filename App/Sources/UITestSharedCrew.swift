#if DEBUG
import MiraNoteKit
import UIKit

/// -UITEST seams for leaving, removing and deleting (ios #321), on the
/// in-memory server:
///
/// - `-SHARED-CREW owner|editor|viewer`: "Lisbon" with Ann Lee and Sam
///   Park, pulled at launch. As owner: Ann is an editor with 3 pages
///   ("Tram 28", "Belem", "Alfama"), Sam a viewer, and the writer has
///   "Ferry"; `-SHARED-CREW-NO-EDITOR` makes Ann a viewer too. As editor
///   or viewer: Ann owns it with "Tram 28", Sam is an editor with
///   "Pasteis", and an editor writer has 4 pages ("Ferry", "Sunset",
///   "Fado", "Miradouro"), a viewer none; `-SHARED-CREW-LONG-NAMES`
///   gives Ann and Sam 40-character names and join dates;
/// - `-SHARED-DEMOTE-IN-BACKGROUND`: once the app goes to the background,
///   Ann makes the writer a viewer; the pull on coming back shows it;
/// - `-SHARED-SAM-LEAVES-IN-BACKGROUND`: once the app goes to the
///   background, Sam leaves "Lisbon" with Sam's own pages (ios #323); the
///   next pull here shows it;
/// - `-SHARED-NOTICES`: Ann removed the writer from "Porto" and deleted
///   "Faro", for Home's one-time notices.
@MainActor
enum UITestSharedCrew {
    static let ann = UITestSharedStory.ann
    static let sam = UITestSharedStory.sam

    /// True when an argument asked for one of these seams.
    static func apply(_ api: FakeSharingAPI, engine: SharingEngine, arguments: [String]) -> Bool {
        if arguments.contains("-SHARED-NOTICES") {
            notices(api, engine: engine)
            return true
        }
        guard let index = arguments.firstIndex(of: "-SHARED-CREW"), arguments.indices.contains(index + 1),
              let role = SharedRole(rawValue: arguments[index + 1]) else { return false }
        let lisbon = crew(api, role: role, noEditor: arguments.contains("-SHARED-CREW-NO-EDITOR"),
                          longNames: arguments.contains("-SHARED-CREW-LONG-NAMES"))
        if arguments.contains("-SHARED-DEMOTE-IN-BACKGROUND") {
            inBackground { api.serverSetRole(.viewer, of: api.me, in: lisbon) }
        }
        if arguments.contains("-SHARED-SAM-LEAVES-IN-BACKGROUND") {
            inBackground { api.serverLeave(sam, from: lisbon) }
        }
        Task { await engine.pull(.joined) }
        return true
    }

    private static func crew(_ api: FakeSharingAPI, role: SharedRole, noEditor: Bool, longNames: Bool) -> UUID {
        let lisbon = UUID()
        api.serverSetName(longNames ? "Annabelle Montgomery-Fitzwilliam Okonkwo" : "Ann Lee", for: ann)
        api.serverSetName(longNames ? "Samantha Bartholomew Kowalczyk-Abernathy" : "Sam Park", for: sam)
        api.serverSetName("Mia Chen", for: api.me)
        let joined = longNames ? [api.me: day(1), ann: day(9), sam: day(10)] : [:]
        if role == .owner {
            api.serverCreate(lisbon, title: "Lisbon", owner: api.me,
                             members: [api.me: .owner, ann: noEditor ? .viewer : .editor, sam: .viewer],
                             joined: joined)
            for (day, title) in ["Tram 28", "Belem", "Alfama"].enumerated() {
                api.serverSave(page: page(title, by: ann, day: 9 + day), in: lisbon)
            }
            api.serverSave(page: page("Ferry", by: api.me, day: 12), in: lisbon)
        } else {
            api.serverCreate(lisbon, title: "Lisbon", owner: ann, members: [ann: .owner, sam: .editor, api.me: role])
            api.serverSave(page: page("Tram 28", by: ann, day: 9), in: lisbon)
            api.serverSave(page: page("Pasteis", by: sam, day: 10), in: lisbon)
            if role == .editor {
                for (day, title) in ["Ferry", "Sunset", "Fado", "Miradouro"].enumerated() {
                    api.serverSave(page: page(title, by: api.me, day: 11 + day), in: lisbon)
                }
            }
        }
        return lisbon
    }

    /// Changes the server once the app goes to the background, as another
    /// phone would.
    private static func inBackground(_ change: @escaping @MainActor () -> Void) {
        let background = UIApplication.didEnterBackgroundNotification
        Task {
            for await _ in NotificationCenter.default.notifications(named: background) {
                change()
                return
            }
        }
    }

    private static func notices(_ api: FakeSharingAPI, engine: SharingEngine) {
        let porto = UUID(), faro = UUID()
        api.serverSetName("Ann Lee", for: ann)
        api.serverCreate(porto, title: "Porto", owner: ann, members: [ann: .owner, api.me: .editor])
        api.serverCreate(faro, title: "Faro", owner: ann, members: [ann: .owner, api.me: .viewer])
        Task {
            await engine.pull(.joined)
            api.serverRemoveMe(from: porto, why: .removed)
            api.serverRemoveMe(from: faro, why: .deleted)
            await engine.pull(.refresh)
        }
    }

    /// Noon UTC on Dec `day`, 2026.
    private static func day(_ day: Int) -> Date {
        DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
                       year: 2026, month: 12, day: day, hour: 12).date ?? Date()
    }

    /// A page of one line of text, written on Dec `day`.
    private static func page(_ title: String, by author: String, day: Int) -> SharedPageChange {
        let date = Self.day(day)
        let line = CanvasItem(content: .text(TextBlock(text: title, pointSize: 24)), position: CGPoint(x: 180, y: 80),
                              size: CGSize(width: 300, height: 60))
        return SharedPageChange(id: UUID(), seq: 0, mode: .own, authorID: author, version: 1,
                                doc: SharedPageDoc(memory: Memory(title: title, createdAt: date, memoryDate: date,
                                                                  items: [line]),
                                                   authors: [line.id.uuidString: author]))
    }
}
#endif
