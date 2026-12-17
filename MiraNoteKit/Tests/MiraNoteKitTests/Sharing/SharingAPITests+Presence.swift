import XCTest
@testable import MiraNoteKit

/// ios #340 (IOS-6) part 2: route 16 and the sync's `editing` rows through
/// the live client, in the shapes api #175 and #176 use
/// (`sharing_pages.put_presence`, `sharing_sync.sync`).
extension SharingAPITests {
    /// A whole answer as `sharing_sync.sync` writes it: every key of a
    /// collection, a page as `page_answer` writes it, `editing` rows with
    /// `_time`'s milliseconds and Z, and a collection with no rows.
    func testTheSyncReadsWhoIsEditingFromTheServersAnswer() async throws {
        let (lisbon, porto, sintra) = (UUID(), UUID(), UUID())
        let (ann, sam) = ("6f1c0c1e-2b7a-4c55-9d3e-0a1b2c3d4e5f", "0d9e8f7a-6b5c-4d3e-8f2a-1b0c9d8e7f6a")
        let memory = Memory(title: "Sintra", createdAt: Date(timeIntervalSince1970: 1_800_000_000), savedAt: Date())
        let doc = try XCTUnwrap(String(data: try SharingJSON.encoder.encode(SharedPageDoc(memory: memory)),
                                       encoding: .utf8))
        let id = { (uuid: UUID) in uuid.uuidString.lowercased() }
        let body = """
            {"collections": [
              {"id": "\(id(lisbon))", "title": "Lisbon", "owner_id": "\(ann)", "cover_page_id": null,
               "role": "editor", "seq": 41, "members": null,
               "pages": [{"id": "\(id(sintra))", "seq": 41, "deleted": false, "mode": "together",
                          "author_id": "\(ann)", "version": 3, "doc": \(doc), "snapshot_asset_id": null,
                          "snapshot_stale": false, "title": "Sintra",
                          "memory_date": "2026-12-11T12:00:00+00:00",
                          "created_at": "2026-12-11T12:00:00.123456+00:00",
                          "updated_at": "2026-12-17T09:59:58.654321+00:00", "updated_by": "\(sam)"}],
               "has_more": false, "resync": false, "page_ids": null,
               "editing": [{"page_id": "\(id(sintra))", "user_id": "\(ann)", "until": "2026-12-17T10:00:31.007Z"},
                           {"page_id": "\(id(sintra))", "user_id": "\(sam)", "until": "2026-12-17T10:00:45.123Z"}]},
              {"id": "\(id(porto))", "title": "Porto", "owner_id": "\(ann)", "cover_page_id": null,
               "role": "viewer", "seq": 7, "members": null, "pages": [], "has_more": false, "resync": false,
               "page_ids": null, "editing": []}],
             "removed": [], "blocked_user_ids": [], "server_time": "2026-12-17T10:00:00.250Z"}
            """
        let answer = try await api(200, body).sync(cursors: [lisbon: 40, porto: 7])

        let first = try XCTUnwrap(answer.collections.first)
        XCTAssertEqual(first.pages.first?.mode, .together)
        XCTAssertEqual(first.editing.map(\.pageID), [sintra, sintra])
        XCTAssertEqual(first.editing.map(\.userID), [ann, sam])
        let iso = ISO8601DateFormatter()
        iso.formatOptions.insert(.withFractionalSeconds)
        XCTAssertEqual(first.editing.last?.until, iso.date(from: "2026-12-17T10:00:45.123Z"))
        XCTAssertEqual(answer.serverTime, iso.date(from: "2026-12-17T10:00:00.250Z"))
        XCTAssertEqual(answer.collections.last?.editing, [])

        let older = try await api(200, """
            {"collections": [{"id": "\(id(lisbon))", "title": "Lisbon", "owner_id": "\(ann)", "role": "editor",
              "seq": 41}], "removed": []}
            """).sync(cursors: [:])
        XCTAssertEqual(older.collections.first?.editing, [], "an answer without rows has none")
    }

    /// Route 16: `PUT .../pages/{page_id}/presence {"editing": bool}`, 204.
    func testPresenceIsAPutOfEditing() async throws {
        let (collection, page) = (UUID(), UUID())
        let live = api(204, "")
        try await live.setPresence(editing: true, page: page, in: collection)
        try await live.setPresence(editing: false, page: page, in: collection)

        let path = "/shared/collections/\(collection.uuidString.lowercased())/pages/\(page.uuidString.lowercased())"
        XCTAssertEqual(seen.map(\.method), ["PUT", "PUT"])
        XCTAssertEqual(seen.map(\.path), [path + "/presence", path + "/presence"])
        XCTAssertEqual(seen.map { $0.body["editing"] as? Bool }, [true, false])
        XCTAssertEqual(seen.first?.auth, "Bearer access-1")
    }
}
