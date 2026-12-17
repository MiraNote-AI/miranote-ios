import Foundation

/// "Sam is adding to this page" (design.md 2.3 and 5.3): who is editing
/// which page, as each sync's `editing` rows say (route 16, api #176).
/// Kept in memory only: a row lasts 45 s, and every pull brings the rows
/// still running.
extension SharingEngine {
    /// Everyone else editing this page now, in the server's order: on a
    /// page made together only (an own page never says so), without the
    /// writer, without anyone they blocked, and without a row whose
    /// `until` has passed on this phone's clock. User ids are uuids, so
    /// they are compared in either case.
    public func editors(of pageID: UUID, in collectionID: UUID) -> [String] {
        guard library.collection(collectionID)?.pages.first(where: { $0.id == pageID })?.mode == .together,
              let rows = editing[collectionID] else { return [] }
        var left = Set(library.blockedUserIDs.map { $0.lowercased() })
        if let me = accountID() { left.insert(me.lowercased()) }
        let time = now()
        return rows.filter {
            $0.pageID == pageID && $0.until > time && left.insert($0.userID.lowercased()).inserted
        }.map(\.userID)
    }

    /// What the editor uses to say the writer is editing (IOS-6's editor
    /// part): best effort, beside the outbox, never through it.
    public func presenceSender() -> SharedPresenceSender {
        SharedPresenceSender(api: api, sleep: sleep)
    }

    /// A sync answer's rows replace those of each collection it lists.
    /// Each `until` moves onto this phone's clock by the answer's
    /// `server_time`, so a phone whose clock is off still counts 45 s.
    func applyEditing(_ answer: SyncAnswer) {
        let shift = answer.serverTime.map { now().timeIntervalSince($0) } ?? 0
        var next = editing
        for remote in answer.collections {
            let rows = remote.editing.map {
                SharedEditing(pageID: $0.pageID, userID: $0.userID, until: $0.until.addingTimeInterval(shift))
            }
            next[remote.id] = rows.isEmpty ? nil : rows
        }
        next = next.filter { library.collection($0.key) != nil }
        if next != editing { editing = next }
    }

    /// Rows past their `until` go, so a screen showing one redraws without
    /// it even while pulls fail.
    func forgetEndedEditing() {
        let time = now()
        let kept = editing.compactMapValues { rows -> [SharedEditing]? in
            let running = rows.filter { $0.until > time }
            return running.isEmpty ? nil : running
        }
        if kept != editing { editing = kept }
    }
}
