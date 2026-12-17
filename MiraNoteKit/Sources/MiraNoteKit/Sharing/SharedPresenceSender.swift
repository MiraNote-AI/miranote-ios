import Foundation

/// Says the writer is editing a page (design.md 2.3, route 16):
/// `editing: true` at once and every 20 s while the editor is open (the
/// server keeps a row 45 s), `editing: false` when it closes. Best
/// effort: a failed call is let go and the next beat tries again, and
/// nothing goes through the outbox. Made by `SharingEngine.presenceSender()`.
@MainActor
public final class SharedPresenceSender {
    public static let interval: TimeInterval = 20

    private let api: SharingAPI
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var beat: Task<Void, Never>?
    /// The page being edited, while `start` holds.
    public private(set) var page: (id: UUID, collection: UUID)?

    public init(api: SharingAPI, sleep: @escaping @Sendable (TimeInterval) async throws -> Void) {
        self.api = api
        self.sleep = sleep
    }

    /// The editor opened this page: `true` now, then every 20 s. Another
    /// page being edited is stopped first; the same one goes on as it is.
    public func start(page pageID: UUID, in collectionID: UUID) {
        if let page, page.id == pageID, page.collection == collectionID { return }
        stop()
        page = (pageID, collectionID)
        beat = Task { [weak self, api, sleep] in
            while !Task.isCancelled {
                try? await api.setPresence(editing: true, page: pageID, in: collectionID)
                guard (try? await sleep(Self.interval)) != nil, !Task.isCancelled, self != nil else { return }
            }
        }
    }

    /// The editor closed: `false`, sent after any `true` still on its way,
    /// so the server does not keep a row the writer has left.
    public func stop() {
        guard let page else { return }
        self.page = nil
        let last = beat
        beat = nil
        last?.cancel()
        Task { [api] in
            await last?.value
            try? await api.setPresence(editing: false, page: page.id, in: page.collection)
        }
    }
}
