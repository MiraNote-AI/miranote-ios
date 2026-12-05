import Foundation

/// A compose job's state, as `GET /collections/jobs/{id}` reports it.
public enum ComposeJobStatus: Equatable, Sendable {
    case running
    case ok(TriggerMemory)
    /// The group did not pass (`reason` e.g. too_few_selected); `message`
    /// is Chinese, shown as is.
    case rejected(reason: String, message: String)
    /// The job failed (`timeout`, `model_error`, `bad_request`).
    case failed(reason: String, message: String)
    /// Unknown or older than 15 minutes (404 `{"status": "expired"}`):
    /// submit again.
    case expired
}

public enum ComposeError: Error, Equatable, Sendable {
    /// No connection, or the request timed out.
    case unreachable
    /// 429: wait and ask again.
    case rateLimited
    /// 400: the meta or photos were refused; the backend's message ("" when
    /// the body carries none).
    case badRequest(String)
    /// 401: the build's beta token is missing or wrong.
    case unauthorized
    /// Any other status, or a body that does not decode.
    case server(Int)
}

/// The photo-collections backend: submit a group, then poll its job.
/// A client implements at least one of the two `submit`s; each defaults
/// to the other.
public protocol ComposeClient: Sendable {
    /// The job id. `metaJSON` is the `meta` field as sent: a life fragment's
    /// (`ComposeMeta.encoded()`) or a repeat theme's (`RepeatComposeMeta`).
    func submit(metaJSON: Data, photos: [(id: String, jpeg: Data)]) async throws -> String
    /// A life fragment's meta, encoded and sent as `metaJSON` by default.
    func submit(_ meta: ComposeMeta, photos: [(id: String, jpeg: Data)]) async throws -> String
    func poll(_ jobId: String) async throws -> ComposeJobStatus
    /// Every job in one request; an id the backend does not return reads
    /// `.expired`, an entry that does not decode `.failed("bad_response")`.
    func pollMany(_ jobIds: [String]) async throws -> [String: ComposeJobStatus]
}

public extension ComposeClient {
    func submit(_ meta: ComposeMeta, photos: [(id: String, jpeg: Data)]) async throws -> String {
        try await submit(metaJSON: meta.encoded(), photos: photos)
    }

    /// For a client that takes a `ComposeMeta` only: a life fragment's meta
    /// goes there; any other is refused, as a 400.
    func submit(metaJSON: Data, photos: [(id: String, jpeg: Data)]) async throws -> String {
        guard let meta = try? JSONDecoder().decode(ComposeMeta.self, from: metaJSON) else {
            throw ComposeError.badRequest("")
        }
        return try await submit(meta, photos: photos)
    }
}

/// `ComposeClient` over the app's `HTTPClient`, which adds the beta token.
/// Each request is short (the work runs in a background job), well under
/// the tunnel's 125 s limit.
public struct LiveComposeClient: ComposeClient {
    private let http: HTTPClient
    private let baseURL: URL
    static let submitTimeout: TimeInterval = 60
    static let pollTimeout: TimeInterval = 20
    /// The reason of a batch entry that does not decode.
    public static let badResponse = "bad_response"

    public init(http: HTTPClient = HTTPClient(), baseURL: URL = MiraNoteConfig.Backend.collectionsBaseURL) {
        self.http = http
        self.baseURL = baseURL
    }

    public func submit(metaJSON: Data, photos: [(id: String, jpeg: Data)]) async throws -> String {
        let boundary = "MiraNote-\(UUID().uuidString)"
        var body = Data()
        func line(_ text: String) { body.append(Data("\(text)\r\n".utf8)) }
        line("--\(boundary)")
        line(#"Content-Disposition: form-data; name="meta""#)
        line("Content-Type: application/json; charset=utf-8")
        line("")
        body.append(metaJSON)
        line("")
        for photo in photos {
            line("--\(boundary)")
            line(#"Content-Disposition: form-data; name="photos"; filename="\#(photo.id).jpg""#)
            line("Content-Type: image/jpeg")
            line("")
            body.append(photo.jpeg)
            line("")
        }
        line("--\(boundary)--")

        var request = URLRequest(url: baseURL.appendingPathComponent("collections/compose"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = Self.submitTimeout
        let data = try await send(request)
        struct Accepted: Decodable {
            let jobId: String
            enum CodingKeys: String, CodingKey { case jobId = "job_id" }
        }
        guard let accepted = try? JSONDecoder().decode(Accepted.self, from: data) else {
            throw ComposeError.server(202)
        }
        return accepted.jobId
    }

    public func poll(_ jobId: String) async throws -> ComposeJobStatus {
        var request = URLRequest(url: baseURL.appendingPathComponent("collections/jobs").appendingPathComponent(jobId))
        request.timeoutInterval = Self.pollTimeout
        let data: Data
        do {
            data = try await http.send(request)
        } catch BackendError.server(status: 404, let detail) where Self.isExpired(detail) {
            return .expired
        } catch let error as BackendError {
            // Any other 404 (a wrong route, the tunnel's page) is a server error.
            throw Self.composeError(error)
        }
        return try Self.status(from: data)
    }

    /// The backend's own answer for a job it no longer knows.
    private static func isExpired(_ detail: String?) -> Bool {
        guard let data = detail?.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["status"] as? String == "expired"
    }

    public func pollMany(_ jobIds: [String]) async throws -> [String: ComposeJobStatus] {
        guard !jobIds.isEmpty else { return [:] }
        var components = URLComponents(url: baseURL.appendingPathComponent("collections/jobs"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "ids", value: jobIds.joined(separator: ","))]
        guard let url = components?.url else { throw ComposeError.server(0) }
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.pollTimeout
        let data = try await send(request)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let jobs = object["jobs"] as? [String: Any]
        else { throw ComposeError.server(200) }
        var result: [String: ComposeJobStatus] = [:]
        for id in jobIds {
            guard let entry = jobs[id], JSONSerialization.isValidJSONObject(entry),
                  let body = try? JSONSerialization.data(withJSONObject: entry)
            else {
                result[id] = .expired
                continue
            }
            // One entry that does not decode fails that job alone, not the batch.
            result[id] = (try? Self.status(from: body)) ?? .failed(reason: Self.badResponse, message: "")
        }
        return result
    }

    static func status(from data: Data) throws -> ComposeJobStatus {
        struct Body: Decodable {
            let status: String
            let reason: String?
            let message: String?
            let memory: TriggerMemory?
        }
        guard let body = try? TriggerMemory.decoder.decode(Body.self, from: data) else {
            throw ComposeError.server(200)
        }
        switch body.status {
        case "running": return .running
        case "ok":
            guard let memory = body.memory else { throw ComposeError.server(200) }
            return .ok(memory)
        case "rejected": return .rejected(reason: body.reason ?? "", message: body.message ?? "")
        case "expired": return .expired
        default: return .failed(reason: body.reason ?? body.status, message: body.message ?? "")
        }
    }

    /// The HTTP client's errors in this contract's terms.
    private func send(_ request: URLRequest) async throws -> Data {
        do {
            return try await http.send(request)
        } catch let error as BackendError {
            throw Self.composeError(error)
        }
    }

    private static func composeError(_ error: BackendError) -> ComposeError {
        switch error {
        case .unreachable, .offline, .timedOut, .answerLost: return .unreachable
        case .decoding: return .server(200)
        // A used-up photo push allowance (api #95) frees up in hours or
        // days, not in the 10 s a rate limit waits: stop at once.
        case .limitReached: return .server(429)
        case .server(let status, let detail):
            switch status {
            case 400: return .badRequest(message(in: detail) ?? "")
            case 401: return .unauthorized
            case 429: return .rateLimited
            default: return .server(status)
            }
        }
    }

    /// The backend's `message`; nil when the body is not its JSON (a
    /// proxy's page is never shown as the message).
    private static func message(in detail: String?) -> String? {
        guard let data = detail?.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object["message"] as? String
    }
}
