import Foundation

/// The `/shared/*` routes on the accounts service (design.md 6.1: a
/// sharing router inside the accounts deployable). Requests go through
/// `HTTPClient`, which carries our access token and renews it once on a
/// 401. No beta token: the server refuses it on every accounts route.
/// Presigned transfers go straight to storage, without our token.
public struct LiveSharingAPI: SharingAPI {
    private let baseURL: URL
    private let client: HTTPClient
    private let storage: URLSession

    public init(
        // Not configured, sharing is not offered, so this is never called.
        baseURL: URL = MiraNoteConfig.Backend.accountsBaseURL ?? MiraNoteConfig.Backend.Beta.accounts,
        client: HTTPClient = HTTPClient(betaToken: nil),
        storage: URLSession = .shared
    ) {
        self.baseURL = baseURL
        self.client = client
        self.storage = storage
    }

    private struct Answer {
        let data: Data
        let status: Int
    }

    private func call(_ method: String, _ path: String, body: some Encodable) async throws -> Answer {
        try await call(method, path, json: try SharingJSON.encoder.encode(body))
    }

    /// One call: the body as JSON, any failure as a `SharingError`.
    private func call(_ method: String, _ path: String, json: Data? = nil) async throws -> Answer {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = json
        }
        do {
            let (data, response) = try await client.sendAnyStatus(request)
            let status = response.statusCode
            guard (200..<300).contains(status) else {
                let detail = data.isEmpty ? nil : String(data: data, encoding: .utf8)
                throw SharingError.answer(status: status, detail: detail, retryAfter: Self.retryAfter(response))
            }
            return Answer(data: data, status: status)
        } catch {
            throw SharingError(error)
        }
    }

    /// `Retry-After` in seconds (what the sharing routes send with a 429).
    /// An HTTP date, or nothing, leaves it to the outbox's own backoff.
    static func retryAfter(_ response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After"),
              let seconds = TimeInterval(value.trimmingCharacters(in: .whitespaces)), seconds >= 0 else { return nil }
        return seconds
    }

    private func decode<T: Decodable>(_ answer: Answer) throws -> T {
        do {
            return try SharingJSON.decoder.decode(T.self, from: answer.data)
        } catch {
            throw SharingError.decoding
        }
    }

    private func path(_ collection: UUID, _ rest: String = "") -> String {
        "shared/collections/\(collection.uuidString.lowercased())" + rest
    }

    // MARK: Routes

    public func profile() async throws -> SharedProfile {
        try decode(try await call("GET", "shared/profile"))
    }

    public func setProfile(displayName: String) async throws -> SharedProfile {
        try decode(try await call("PUT", "shared/profile", body: SharedProfile(displayName: displayName)))
    }

    private struct Title: Encodable { let title: String }

    public func putCollection(_ id: UUID, title: String) async throws -> CollectionPut {
        try await call("PUT", path(id), body: Title(title: title)).status == 201 ? .created : .renamed
    }

    public func deleteCollection(_ id: UUID) async throws {
        _ = try await call("DELETE", path(id))
    }

    private struct Cursors: Encodable { let cursors: [String: Int] }

    public func sync(cursors: [UUID: Int]) async throws -> SyncAnswer {
        let keyed = Dictionary(uniqueKeysWithValues: cursors.map { ($0.key.uuidString.lowercased(), $0.value) })
        return try decode(try await call("POST", "shared/sync", body: Cursors(cursors: keyed)))
    }

    private struct Role: Encodable { let role: SharedRole }

    public func setRole(_ role: SharedRole, of userID: String, in collection: UUID) async throws -> SharedMember {
        try decode(try await call("PATCH", path(collection, "/members/\(userID)"), body: Role(role: role)))
    }

    public func removeMember(_ userID: String, from collection: UUID) async throws {
        _ = try await call("DELETE", path(collection, "/members/\(userID)"))
    }

    private struct NewOwner: Encodable {
        let userID: String
        enum CodingKeys: String, CodingKey { case userID = "user_id" }
    }

    public func transferOwner(of collection: UUID, to userID: String) async throws {
        _ = try await call("POST", path(collection, "/owner"), body: NewOwner(userID: userID))
    }

    private struct LinkAsk: Encodable { let role: SharedRole, reset: Bool }

    public func link(for collection: UUID, role: SharedRole, reset: Bool) async throws -> SharedLink {
        try decode(try await call("POST", path(collection, "/links"), body: LinkAsk(role: role, reset: reset)))
    }

    public func revokeLink(_ linkID: UUID, in collection: UUID) async throws {
        _ = try await call("DELETE", path(collection, "/links/\(linkID.uuidString.lowercased())"))
    }

    public func linkInfo(token: String) async throws -> SharedLinkInfo {
        try decode(try await call("GET", "shared/links/\(token)"))
    }

    private struct JoinAsk: Encodable {
        let displayName: String?
        enum CodingKeys: String, CodingKey { case displayName = "display_name" }
    }

    public func join(token: String, displayName: String?) async throws -> JoinAnswer {
        try decode(try await call("POST", "shared/links/\(token)/join", body: JoinAsk(displayName: displayName)))
    }

    private func pagePath(_ pageID: UUID, _ collection: UUID, _ rest: String = "") -> String {
        path(collection, "/pages/\(pageID.uuidString.lowercased())" + rest)
    }

    public func putPage(_ pageID: UUID, in collection: UUID, save: PageSave) async throws -> PageSaved {
        try decode(try await call("PUT", pagePath(pageID, collection), body: save))
    }

    public func page(_ pageID: UUID, in collection: UUID) async throws -> SharedPageChange {
        try decode(try await call("GET", pagePath(pageID, collection)))
    }

    public func deletePage(_ pageID: UUID, in collection: UUID) async throws {
        _ = try await call("DELETE", pagePath(pageID, collection))
    }

    private struct Editing: Encodable { let editing: Bool }

    public func setPresence(editing: Bool, page pageID: UUID, in collection: UUID) async throws {
        _ = try await call("PUT", pagePath(pageID, collection, "/presence"), body: Editing(editing: editing))
    }

    private struct Registered: Decodable {
        let upload: UploadTarget?
    }

    public func registerAsset(_ asset: AssetRegistration, in collection: UUID) async throws -> AssetRegistered {
        let answer = try await call("POST", path(collection, "/assets"), body: asset)
        let registered: Registered = try decode(answer)
        if answer.status == 201, let target = registered.upload { return .upload(target) }
        return .ready
    }

    private struct AssetIDs: Encodable {
        let assetIDs: [UUID]
        enum CodingKeys: String, CodingKey { case assetIDs = "asset_ids" }
    }

    private struct URLsAnswer: Decodable {
        let urls: [String: URL]
        let expiresAt: Date
        enum CodingKeys: String, CodingKey { case urls, expiresAt = "expires_at" }
    }

    public func assetURLs(_ assetIDs: [UUID], in collection: UUID) async throws -> AssetURLs {
        let answer: URLsAnswer = try decode(try await call("POST", path(collection, "/assets/urls"),
                                                            body: AssetIDs(assetIDs: assetIDs)))
        let urls = answer.urls.reduce(into: [UUID: URL]()) { result, pair in
            if let id = UUID(uuidString: pair.key) { result[id] = pair.value }
        }
        return AssetURLs(urls: urls, expiresAt: answer.expiresAt)
    }

    private struct ReportID: Decodable {
        let reportID: UUID
        enum CodingKeys: String, CodingKey { case reportID = "report_id" }
    }

    public func report(_ report: SharedReport) async throws -> UUID {
        let answer: ReportID = try decode(try await call("POST", "shared/reports", body: report))
        return answer.reportID
    }

    public func block(_ userID: String) async throws {
        _ = try await call("PUT", "shared/blocks/\(userID)")
    }

    public func unblock(_ userID: String) async throws {
        _ = try await call("DELETE", "shared/blocks/\(userID)")
    }

    private struct Blocks: Decodable { let blocks: [BlockedUser] }

    public func blocks() async throws -> [BlockedUser] {
        let answer: Blocks = try decode(try await call("GET", "shared/blocks"))
        return answer.blocks
    }

    // MARK: Storage

    public func upload(_ data: Data, to target: UploadTarget) async throws {
        var request = URLRequest(url: target.url)
        request.httpMethod = target.method
        for (field, value) in target.headers { request.setValue(value, forHTTPHeaderField: field) }
        _ = try await transfer(request, body: data)
    }

    public func download(_ url: URL) async throws -> Data {
        try await transfer(URLRequest(url: url), body: nil)
    }

    /// A presigned request. Any refusal is retried: a new registration or
    /// URL is asked for each time, which mends an expired signature.
    private func transfer(_ request: URLRequest, body: Data?) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            if let body {
                (data, response) = try await storage.upload(for: request, from: body)
            } else {
                (data, response) = try await storage.data(for: request)
            }
        } catch {
            throw SharingError.network((error as? URLError)?.code == .notConnectedToInternet ? .offline : .unreachable)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw SharingError.unavailable(status: status) }
        return data
    }
}
