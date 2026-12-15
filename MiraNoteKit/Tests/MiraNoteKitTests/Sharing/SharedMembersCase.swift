import XCTest
@testable import MiraNoteKit

/// ios #321's fixture: "Lisbon" on the fake server with Ann and Sam, pages
/// by any of them, a journal copy's origin, and the error a call throws.
class SharedMembersCase: SharingSyncCase {
    let sam = "00000000-0000-4000-8000-0000000000b2"

    /// "Lisbon" on the server, owned by `owner`, pulled here.
    func lisbon(_ engine: SharingEngine, owner: String? = nil,
                members: [String: SharedRole]) async -> UUID {
        let id = UUID()
        api.serverCreate(id, title: "Lisbon", owner: owner ?? me, members: members)
        await engine.pull(.joined)
        return id
    }

    /// A page by `author` on the server, with a photo stored there.
    @discardableResult
    func save(_ title: String, by author: String, in collection: UUID) -> UUID {
        let photo = UUID(), id = UUID()
        let item = CanvasItem(content: .image(ImageRef(displayName: "p", fileName: "\(photo.uuidString).jpg")),
                              position: .zero)
        api.serverStore(asset: photo, data: Data(title.utf8))
        api.serverSave(page: SharedPageChange(id: id, seq: 0, mode: .own, authorID: author, version: 1,
                                              doc: SharedPageDoc(memory: Memory(title: title, items: [item]),
                                                                 authors: [item.id.uuidString: author])),
                       in: collection)
        return id
    }

    /// The journal page `journalID` has a copy, `pageID`, in `collection`.
    func origin(_ engine: SharingEngine, journal journalID: UUID = UUID(), page pageID: UUID,
                in collection: UUID) -> String {
        engine.update {
            $0.origins[journalID.uuidString] = [SharedOrigin(collectionID: collection, pageID: pageID,
                                                             copiedSavedAt: nil)]
        }
        return journalID.uuidString
    }

    func files(_ engine: SharingEngine) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: engine.store.mediaDirectory.path)) ?? []
    }

    func kinds(_ engine: SharingEngine) -> [OutboxOperation.Kind] { engine.library.outbox.map(\.kind) }

    func refusal(_ error: Error?) -> SharingReason? {
        if case .refused(_, let reason, _)? = error as? SharingError { return reason }
        return nil
    }
}

/// The error `body` throws, failing the test when it throws none.
@MainActor
func XCTAssertThrowsAndReturn(_ body: () throws -> Void, file: StaticString = #filePath,
                              line: UInt = #line) -> Error? {
    do {
        try body()
        XCTFail("did not throw", file: file, line: line)
        return nil
    } catch {
        return error
    }
}
