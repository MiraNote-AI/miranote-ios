import XCTest
@testable import MiraNoteKit

/// ios #316 part 3: the live client speaks design.md 6.2's JSON, carries
/// our token (never the beta one), and reads refusals into typed reasons.
@MainActor
final class SharingAPITests: XCTestCase {
    private struct Seen {
        let method: String
        let path: String
        let body: [String: Any]
        let auth: String?
    }

    private var seen: [Seen] = []
    private let base = URL(string: "https://accounts.test")!

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    /// Answers every request with `status` and `body`, recording it.
    private func api(_ status: Int = 200, _ body: String = "{}", headers: [String: String]? = nil) -> LiveSharingAPI {
        StubURLProtocol.handler = { [unowned self] request in
            let sent = (try? JSONSerialization.jsonObject(with: request.capturedBody ?? Data())) as? [String: Any]
            seen.append(Seen(method: request.httpMethod ?? "", path: request.url?.path ?? "", body: sent ?? [:],
                             auth: request.value(forHTTPHeaderField: "Authorization")))
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: headers)!
            return (response, Data(body.utf8))
        }
        let tokens = AccountTokens(accessToken: "access-1", refreshToken: "refresh-1", userID: "user-1",
                                   accessExpiresAt: Date().addingTimeInterval(3600))
        let account = Account(store: InMemoryTokenStore(tokens), api: FakeAccountsAPI(), apple: FakeApple())
        let session = StubURLProtocol.makeSession()
        let client = HTTPClient(session: session, betaToken: "beta", userTokens: account)
        return LiveSharingAPI(baseURL: base, client: client, storage: session)
    }

    private func doc() -> SharedPageDoc {
        let item = CanvasItem(content: .image(ImageRef(displayName: "Tram", fileName: "A7D2.jpg")),
                              position: CGPoint(x: 120, y: 340), size: CGSize(width: 170, height: 220))
        let memory = Memory(title: "Tram 28", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                            savedAt: Date(), items: [item])
        return SharedPageDoc(memory: memory, authors: [item.id.uuidString: "user-1"])
    }

    func testSyncSendsCursorsAndReadsChanges() async throws {
        let collection = UUID()
        let page = UUID()
        let body = """
            {"collections": [{"id": "\(collection.uuidString.lowercased())", "title": "Lisbon", "owner_id": "u2",
              "role": "editor", "seq": 12, "members": [{"user_id": "u2", "display_name": "Ann", "role": "owner"}],
              "pages": [{"id": "\(page.uuidString.lowercased())", "seq": 12, "deleted": true}], "has_more": true}],
             "removed": [{"id": "\(UUID().uuidString)", "why": "deleted"}],
             "server_time": "2026-12-12T10:00:00.123456+00:00"}
            """
        let answer = try await api(200, body).sync(cursors: [collection: 7])

        XCTAssertEqual(seen.first?.method, "POST")
        XCTAssertEqual(seen.first?.path, "/shared/sync")
        XCTAssertEqual(seen.first?.body["cursors"] as? [String: Int], [collection.uuidString.lowercased(): 7])
        XCTAssertEqual(seen.first?.auth, "Bearer access-1", "our token, not the beta one")
        let first = try XCTUnwrap(answer.collections.first)
        XCTAssertEqual(first.seq, 12)
        XCTAssertEqual(first.members, [SharedMember(userID: "u2", displayName: "Ann", role: .owner)])
        XCTAssertEqual(first.pages, [SharedPageChange(id: page, seq: 12, deleted: true)])
        XCTAssertTrue(first.hasMore)
        XCTAssertFalse(first.resync)
        XCTAssertEqual(answer.removed.first?.why, .deleted)
        XCTAssertNotNil(answer.serverTime, "Python's isoformat with microseconds reads")
    }

    func testPageSaveSendsTheDocWithoutLocalFields() async throws {
        let collection = UUID()
        let page = UUID()
        let snapshot = UUID()
        let save = PageSave(baseVersion: 3, mode: .own, doc: doc(), snapshotAssetID: snapshot)
        let saved = try await api(200, #"{"version": 4, "seq": 30}"#).putPage(page, in: collection, save: save)

        XCTAssertEqual(saved, PageSaved(version: 4, seq: 30))
        let sent = try XCTUnwrap(seen.first)
        XCTAssertEqual(sent.method, "PUT")
        let ids = (collection.uuidString.lowercased(), page.uuidString.lowercased())
        XCTAssertEqual(sent.path, "/shared/collections/\(ids.0)/pages/\(ids.1)")
        XCTAssertEqual(sent.body["base_version"] as? Int, 3)
        XCTAssertEqual(sent.body["mode"] as? String, "own")
        XCTAssertEqual(sent.body["snapshot_asset_id"] as? String, snapshot.uuidString)
        let wire = try XCTUnwrap(sent.body["doc"] as? [String: Any])
        XCTAssertEqual(wire["format"] as? Int, 1)
        let memory = try XCTUnwrap(wire["memory"] as? [String: Any])
        XCTAssertEqual(memory["title"] as? String, "Tram 28")
        XCTAssertEqual(memory["createdAt"] as? String, "2027-01-15T08:00:00.000Z", "the app's keys, ISO dates")
        for local in ["isDraft", "hasBeenSaved", "savedAt"] {
            XCTAssertNil(memory[local], "\(local) stays on the phone")
        }
        XCTAssertEqual((wire["authors"] as? [String: String])?.values.first, "user-1")

        let decoded = try SharingJSON.decoder.decode(SharedPageDoc.self,
                                                     from: try SharingJSON.encoder.encode(doc()))
        XCTAssertEqual(decoded.memory.title, "Tram 28")
        XCTAssertTrue(decoded.memory.hasBeenSaved, "a shared page reads as saved")
        XCTAssertFalse(decoded.memory.isDraft)
    }

    func testCollectionPutTellsMadeFromRenamed() async throws {
        let made = try await api(201, #"{"id": "x"}"#).putCollection(UUID(), title: "Lisbon")
        XCTAssertEqual(made, .created)
        XCTAssertEqual(seen.first?.body["title"] as? String, "Lisbon")
        let renamed = try await api(200, #"{"id": "x"}"#).putCollection(UUID(), title: "Lisbon, May")
        XCTAssertEqual(renamed, .renamed)
    }

    func testAssetRegistrationUploadAndURLs() async throws {
        let collection = UUID()
        let asset = UUID()
        let registration = AssetRegistration(assetID: asset, pageID: UUID(), kind: .photo, contentType: "image/jpeg",
                                             byteSize: 3, sha256: "abc")
        let upload = """
            {"upload": {"url": "https://r2.test/c/x/\(asset)", "method": "PUT",
              "headers": {"Content-Type": "image/jpeg"}, "expires_at": "2026-12-12T10:15:00Z"}}
            """
        let registered = try await api(201, upload).registerAsset(registration, in: collection)
        guard case .upload(let target) = registered else { return XCTFail("expected an upload") }
        XCTAssertEqual(seen.last?.body["byte_size"] as? Int, 3)
        XCTAssertEqual(seen.last?.body["kind"] as? String, "photo")
        XCTAssertEqual(target.headers, ["Content-Type": "image/jpeg"])

        try await api(200).upload(Data([1, 2, 3]), to: target)
        XCTAssertEqual(seen.last?.method, "PUT")
        XCTAssertEqual(seen.last?.path, "/c/x/\(asset)")
        XCTAssertNil(seen.last?.auth, "storage gets no token of ours")

        let ready = try await api(200, #"{"ready": true}"#).registerAsset(registration, in: collection)
        XCTAssertEqual(ready, .ready)

        let urls = try await api(200, """
            {"urls": {"\(asset.uuidString.lowercased())": "https://r2.test/get"}, "expires_at": "2026-12-12T11:00:00Z"}
            """).assetURLs([asset], in: collection)
        XCTAssertEqual(urls.urls[asset], URL(string: "https://r2.test/get"))
        XCTAssertEqual(seen.last?.body["asset_ids"] as? [String], [asset.uuidString])
    }

    func testOtherRoutesUseDesignPaths() async throws {
        let collection = UUID()
        let lower = collection.uuidString.lowercased()
        let api = api(200, #"{"user_id": "u3", "role": "viewer", "display_name": null, "blocks": []}"#)
        _ = try await api.setRole(.viewer, of: "u3", in: collection)
        try await api.removeMember("u3", from: collection)
        try await api.transferOwner(of: collection, to: "u3")
        try await api.deleteCollection(collection)
        try await api.block("u3")
        _ = try await api.blocks()
        XCTAssertEqual(seen.map { "\($0.method) \($0.path)" }, [
            "PATCH /shared/collections/\(lower)/members/u3", "DELETE /shared/collections/\(lower)/members/u3",
            "POST /shared/collections/\(lower)/owner", "DELETE /shared/collections/\(lower)",
            "PUT /shared/blocks/u3", "GET /shared/blocks"
        ])
        XCTAssertEqual(seen[0].body["role"] as? String, "viewer")
        XCTAssertEqual(seen[2].body["user_id"] as? String, "u3")
    }

    /// The answers as api #174 sends them (its report, "For the app").
    func testTheAnswersOfApi174Read() async throws {
        let collection = UUID()
        let lower = collection.uuidString.lowercased()
        let made = #"{"id": "\#(lower)", "title": "Lisbon", "owner_id": "u1", "seq": 2, "#
            + #""created_at": "2026-12-12T10:00:00.123456+00:00", "updated_at": "2026-12-12T10:00:00+00:00"}"#
        let created = try await api(201, made).putCollection(collection, title: "Lisbon")
        XCTAssertEqual(created, .created)
        let renamed = try await api(200, made).putCollection(collection, title: "Lisbon")
        XCTAssertEqual(renamed, .renamed)
        let joined = try await api(200, #"{"collection_id": "\#(lower)", "role": "viewer"}"#)
            .join(token: "t", displayName: nil)
        XCTAssertEqual(joined, JoinAnswer(collectionID: collection, role: .viewer))
        try await api(200, #"{"collection_id": "\#(lower)", "owner_id": "u3", "role": "editor"}"#)
            .transferOwner(of: collection, to: "u3")
        let member = try await api(200, #"{"user_id": "u3", "role": "viewer", "display_name": "Sam", "#
                                   + #""joined_at": "2026-12-12T10:00:00+00:00"}"#)
            .setRole(.viewer, of: "u3", in: collection)
        XCTAssertEqual(member, SharedMember(userID: "u3", displayName: "Sam", role: .viewer,
                                            joinedAt: Date(timeIntervalSince1970: 1_797_069_600)))
    }

    /// Route 11 as api #174 and #175 answer it, asked signed out (no token
    /// at all), and route 12 with the name that answers `profile_required`
    /// (ios #318).
    func testALinkIsPreviewedSignedOutAndJoinedWithAName() async throws {
        let token = "Xb3kQ9-r_T0aZ8mNpL2vW7yH4cD6eF1gJ5uK0oS3tA9"
        let preview = #"{"collection": {"title": "Porto", "owner_name": null, "member_count": 3, "#
            + #""page_count": 12, "cover_url": "https://r2.test/c/1/2?X-Amz-Signature=abc"}, "role": "viewer", "#
            + #""expires_at": "2026-12-28T10:00:00+00:00", "member": false}"#
        StubURLProtocol.handler = { [unowned self] request in
            seen.append(Seen(method: request.httpMethod ?? "", path: request.url?.path ?? "", body: [:],
                             auth: request.value(forHTTPHeaderField: "Authorization")))
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data(preview.utf8))
        }
        let signedOut = Account(store: InMemoryTokenStore(nil), api: FakeAccountsAPI(), apple: FakeApple())
        let session = StubURLProtocol.makeSession()
        let anonymous = LiveSharingAPI(baseURL: base, client: HTTPClient(session: session, betaToken: nil,
                                                                         userTokens: signedOut), storage: session)
        let info = try await anonymous.linkInfo(token: token)
        XCTAssertEqual(seen.map { "\($0.method) \($0.path)" }, ["GET /shared/links/\(token)"])
        XCTAssertNil(seen[0].auth, "signed out: no token, never the beta one")
        XCTAssertNil(info.collection.ownerName)
        XCTAssertEqual(info.collection.memberCount, 3)
        XCTAssertEqual(info.collection.pageCount, 12)
        XCTAssertEqual(info.collection.coverURL?.host(), "r2.test")
        XCTAssertEqual(info.role, .viewer)
        XCTAssertFalse(info.member)

        seen = []
        let collection = UUID()
        _ = try await api(200, #"{"collection_id": "\#(collection.uuidString)", "role": "viewer"}"#)
            .join(token: token, displayName: "Mia")
        XCTAssertEqual(seen.map { "\($0.method) \($0.path)" }, ["POST /shared/links/\(token)/join"])
        XCTAssertEqual(seen[0].body["display_name"] as? String, "Mia")
        XCTAssertEqual(seen[0].auth, "Bearer access-1")
        let suspended = await failure(403, #"{"reason": "suspended", "detail": "Your sharing is suspended."}"#)
        XCTAssertEqual(suspended, .refused(status: 403, reason: .suspended, detail: "Your sharing is suspended."))
    }

    /// A resync names every page there is (ios #316's contract for api #176).
    func testAResyncReadsItsPageIDs() async throws {
        let page = UUID()
        let body = #"{"collections": [{"id": "\#(UUID().uuidString)", "title": "L", "owner_id": "u2", "#
            + #""role": "viewer", "seq": 40, "pages": [], "resync": true, "page_ids": ["\#(page.uuidString)"]}], "#
            + #""removed": []}"#
        let answer = try await api(200, body).sync(cursors: [:])
        XCTAssertEqual(answer.collections.first?.resync, true)
        XCTAssertEqual(answer.collections.first?.pageIDs, [page])
    }

    func testARateLimitCarriesRetryAfter() async {
        let limited = #"{"reason": "rate_limited", "detail": "Too many requests."}"#
        let error = await failure(429, limited, headers: ["Retry-After": "30"])
        XCTAssertEqual(error, .rateLimited(retryAfter: 30))
        XCTAssertEqual(error?.isRetryable, true)
        let dated = await failure(429, limited, headers: ["Retry-After": "Wed, 21 Oct 2026 07:28:00 GMT"])
        XCTAssertEqual(dated, .rateLimited(retryAfter: nil), "a date: the outbox's own backoff")
    }

    // MARK: Refusals

    private func failure(_ status: Int, _ body: String, headers: [String: String]? = nil) async -> SharingError? {
        do {
            _ = try await api(status, body, headers: headers).putPage(UUID(), in: UUID(),
                                                    save: PageSave(baseVersion: 0, mode: .own, doc: doc(),
                                                                   snapshotAssetID: nil))
            return nil
        } catch {
            return error as? SharingError
        }
    }

    func testReasonCodesBecomeTypedErrors() async {
        let conflict = await failure(409, #"{"reason": "version_conflict", "detail": "x", "current_version": 7}"#)
        XCTAssertEqual(conflict, .refused(status: 409, reason: .versionConflict(currentVersion: 7), detail: "x"))
        let quota = await failure(429, #"{"reason": "quota_exceeded", "used": 10, "limit": 9}"#)
        XCTAssertEqual(quota, .refused(status: 429, reason: .quotaExceeded(used: 10, limit: 9), detail: nil))
        let role = await failure(403, #"{"reason": "forbidden_role"}"#)
        XCTAssertEqual(role, .refused(status: 403, reason: .forbiddenRole, detail: nil))
        let unknown = await failure(422, #"{"reason": "new_rule"}"#)
        XCTAssertEqual(unknown, .refused(status: 422, reason: .other("new_rule"), detail: nil))
        let bare404 = await failure(404, "")
        XCTAssertEqual(bare404, .refused(status: 404, reason: .notFound, detail: nil))
        XCTAssertEqual(SharingReason.forbiddenRole.code, "forbidden_role")
        XCTAssertEqual(SharingReason.versionConflict(currentVersion: 2).code, "version_conflict")
    }

    func testServerFailuresAndRateLimitsAreRetried() async {
        let down = await failure(503, "<html>tunnel</html>")
        XCTAssertEqual(down, .unavailable(status: 503))
        XCTAssertEqual(down?.isRetryable, true)
        let slow = await failure(429, #"{"detail": "slow down"}"#)
        XCTAssertEqual(slow, .rateLimited(retryAfter: nil))
        XCTAssertEqual(slow?.isRetryable, true)
        let refused = await failure(422, #"{"reason": "invalid_doc"}"#)
        XCTAssertEqual(refused?.isRetryable, false)
        XCTAssertEqual(SharingError(BackendError.offline), .network(.offline))
        XCTAssertEqual(SharingError(BackendError.offline).isRetryable, true)
        XCTAssertEqual(SharingError(AccountError.signedOut), .signedOut)
        XCTAssertEqual(SharingError(AccountError.signedOut).isRetryable, false)
    }
}
