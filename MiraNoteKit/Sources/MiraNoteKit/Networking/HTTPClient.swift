import Foundation

/// Errors surfaced by the live backend services. The `LocalizedError` text is
/// what the view models put into `lastError` for the user to see (spec D9 --
/// failures are visible, never silently faked).
public enum BackendError: Error, Equatable {
    /// Transport failure: server down, DNS.
    case unreachable
    /// The phone has no network (no Wi-Fi or cellular, or cellular data
    /// is off for the app).
    case offline
    /// The server accepted the connection but never answered in time.
    case timedOut
    /// The request went out, but its answer was lost: the connection
    /// dropped, or what came back could not be read. The server may have
    /// acted on it.
    case answerLost
    /// Server returned a non-2xx status. `detail` is the response body, if any.
    case server(status: Int, detail: String?)
    /// Response body could not be decoded into the expected shape.
    case decoding
    /// A 429 with `reason: quota` (api #95 step 3): the signed-in writer
    /// used up this feature's allowance for its window.
    case limitReached(AILimit)
}

/// Which allowance ran out, from the AI service's 429 body
/// `{"reason": "quota", "feature", "plan", ...}`.
public struct AILimit: Equatable, Sendable {
    /// `chat`, `expand`, `image_generate`, `image_edit`, `photo_push`, `mood`.
    public let feature: String
    /// `free`, `plus` or `beta`: only a free writer is offered Plus. A
    /// beta cap is shared by every tester; Plus cannot lift it (#311).
    public let plan: String
    /// When the allowance comes back (`resets_at`), if the body says.
    public let resetsAt: Date?

    public init(feature: String, plan: String, resetsAt: Date? = nil) {
        self.feature = feature
        self.plan = plan
        self.resetsAt = resetsAt
    }

    public var isFree: Bool { plan != "plus" && plan != "beta" }

    /// When the allowance comes back: the body's `resets_at`, else the
    /// next 00:00 UTC, when the daily caps reset.
    func resetTime(after now: Date = .now) -> Date {
        if let resetsAt { return resetsAt }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.startOfDay(for: now).addingTimeInterval(86_400)
    }

    /// The limit in a 429 body, nil for any other 429 (the beta token's
    /// rate limit has no `reason`).
    init?(body: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              object["reason"] as? String == "quota" else { return nil }
        self.init(
            feature: object["feature"] as? String ?? "", plan: object["plan"] as? String ?? "free",
            resetsAt: (object["resets_at"] as? String).flatMap(BackendError.isoDate)
        )
    }
}

extension BackendError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreachable, .answerLost:
            return String(appCopy: """
                Couldn't reach MiraNote's AI server. Check your connection -- \
                if that is fine, the server is offline and the team needs to know.
                """)
        case .offline:
            return String(appCopy: "You're offline. Check your connection and try again.")
        case .timedOut:
            return String(appCopy: """
                That took longer than the server allows. Try again once; \
                if it fails a second time, tell the team rather than retrying.
                """)
        case .server(let status, let detail):
            return Self.guardMessage(status: status, detail: detail) ?? Self.message(for: status, detail: detail)
        case .decoding:
            return String(appCopy: "The server sent an unexpected response.")
        case .limitReached(let limit):
            if limit.plan == "beta" { return Self.betaCapMessage(limit) }
            return limit.isFree
                ? String(appCopy: "You've reached the free limit for this. MiraNote Plus gives you more.")
                : String(appCopy: "You've reached this limit for now. Try again later.")
        }
    }

    /// The beta's daily cap is shared by every tester: no Plus offer, just
    /// when it comes back, in the phone's time (#311). The cap resets at
    /// 00:00 UTC, which can be the phone's next day (4:00 PM in Los Angeles
    /// for a writer there at 5:00 PM): then the copy says "tomorrow", and
    /// should it ever be later still, the date as well as the time.
    static func betaCapMessage(_ limit: AILimit, now: Date = .now, timeZone: TimeZone = .current,
                               locale: Locale = AppSettings.shared.language.locale) -> String {
        let resets = limit.resetTime(after: now)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: resets)).day ?? 0
        let time = resets.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                     locale: locale, timeZone: timeZone))
        switch days {
        case ...0:
            return String(appCopy: """
                The beta's shared allowance for this is used up today. \
                It resets at \(time).
                """)
        case 1:
            return String(appCopy: """
                The beta's shared allowance for this is used up today. \
                It resets tomorrow at \(time).
                """)
        default:
            let when = resets.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                                         locale: locale, timeZone: timeZone))
            return String(appCopy: """
                The beta's shared allowance for this is used up today. \
                It resets on \(when).
                """)
        }
    }

    /// A 429 or 503 a dictation can wait out: its take is kept to send
    /// again, not recorded anew (#311).
    public var keepsTheTake: Bool {
        switch self {
        case .limitReached: return true
        case .server(let status, _): return status == 429 || status == 503
        default: return false
        }
    }

    /// The caption for a kept take: why, then how to send the recording
    /// again ("recording", as the rest of the app's copy says).
    public var keptTakeCaption: String {
        String(appCopy: "\(localizedDescription) Tap the mic to send this recording again.")
    }

    /// A 503 from the AI services' account guard says why in its `reason`
    /// (miranote-api #112, #118): the accounts service did not answer, or
    /// the feature's daily cost budget is used up until `resets_at`, shown
    /// in the phone's time. nil for any other answer, which the status
    /// table words (a 503 by the rest of its body).
    static func guardMessage(status: Int, detail: String?, timeZone: TimeZone = .current) -> String? {
        guard status == 503, let data = detail?.data(using: .utf8),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        switch body["reason"] as? String {
        case "accounts_unavailable":
            return String(appCopy: "MiraNote's sign-in service isn't answering right now. Try again shortly.")
        case "service_paused":
            guard let back = (body["resets_at"] as? String).flatMap(isoDate) else {
                return String(appCopy: "Mira has paused this for now. Try again later.")
            }
            let style = Date.FormatStyle(date: .omitted, time: .shortened,
                                         locale: AppSettings.shared.language.locale, timeZone: timeZone)
            return String(appCopy: "Mira has paused this for now. Try again after \(back.formatted(style)).")
        default:
            return nil
        }
    }

    /// The `detail` of the image service's 503 when its provider's quota or
    /// its queue is full: `QUOTA_DETAIL` in miranote-api
    /// `poc/image-generation/main.py`. /stylize says `"reason": "busy"`.
    private static let busyDetail = "image generation is busy right now; wait a moment and try again"

    /// A 503 is not one thing (#312): the image service busy, the account
    /// guard's reasons (`guardMessage`), the Vision helper down, or a page
    /// from Cloudflare or the tunnel. A `reason` decides when the body has
    /// one, else a `detail` this build knows; anything else is said
    /// without a guess at the cause.
    private static func unavailableMessage(detail: String?) -> String {
        let body = detail?.data(using: .utf8)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let reason = body?["reason"] as? String
        if reason == "busy" || (reason == nil && body?["detail"] as? String == busyDetail) {
            // The image service's own words, as /stylize's busy reads
            // (ImageEditError): a moment's wait is the fix, not the phone.
            return String(appCopy: "Mira is busy right now. Wait a moment and try again.")
        }
        return String(appCopy: """
            The AI server could not do that right now. Try again; \
            if it keeps happening, tell the team.
            """)
    }

    /// A time as Python's `isoformat()` writes it, with or without
    /// fractional seconds.
    fileprivate static func isoDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: text)
    }

    /// Statuses this deployment can actually produce, each paired with the one
    /// action that resolves it.
    ///
    /// The raw code is deliberately absent from these: a tester who reads
    /// "status 429" reports "the app is broken", which is the triage problem
    /// this mapping exists to remove. Anything unmapped still shows its code,
    /// because an unexpected status is a developer's problem and the number is
    /// the useful part. A 503 is read by its `detail` as well.
    private static func message(for status: Int, detail: String?) -> String {
        switch status {
        case 401:
            // Covers both cases, because the first one to actually happen was
            // the one the earlier wording denied: a TestFlight build that was
            // never given a token at all, not one whose token was rotated.
            return String(appCopy: """
                This build cannot get into the beta -- its access was never set \
                up, or has since been replaced. Ask the team for an updated \
                build; reinstalling this one will not help.
                """)
        case 429:
            return String(appCopy: """
                You are sending requests faster than the beta allows. \
                Wait about a minute and it clears on its own.
                """)
        case 502:
            return String(appCopy: """
                MiraNote's AI server is not running. It lives on a Mac someone \
                has to start -- let the team know.
                """)
        case 503:
            return unavailableMessage(detail: detail)
        case 504:
            // A service gave up on a request that ran past its own time
            // budget. Unlike .timedOut nothing is wrong with the connection,
            // so a retry is the whole fix. Generic on purpose: this table
            // serves every endpoint, and /generate says "picture" itself
            // (GenerationTimeoutError).
            return String(appCopy: """
                The server took too long to answer. Try again; \
                if it keeps happening, tell the team.
                """)
        case 530:
            return String(appCopy: """
                The link to MiraNote's AI server is down, most likely because \
                its Mac is asleep or off the network. Let the team know.
                """)
        default:
            return String(appCopy: "The server returned an error (status \(status)).")
        }
    }
}

/// A minimal async HTTP client over `URLSession`. The session is injected so
/// tests can supply a stubbed `URLProtocol`. Transport failures and non-2xx
/// responses are mapped to typed `BackendError`s.
public struct HTTPClient: Sendable {
    private let session: URLSession
    private let betaToken: String?
    private let userTokens: UserTokenSource?

    /// `userTokens`: signed in, requests carry our access token instead of
    /// the beta token (api #95 step 3). The accounts service's own calls
    /// pass nil: a refresh must never wait on a refresh.
    public init(
        session: URLSession = .shared,
        betaToken: String? = MiraNoteConfig.Backend.betaToken,
        userTokens: UserTokenSource? = UserTokens.current
    ) {
        self.session = session
        self.betaToken = betaToken
        self.userTokens = userTokens
    }

    /// Send a prepared request; return the body data on a 2xx response.
    ///
    /// The bearer token is attached here rather than at each call site. This
    /// is the one funnel every request passes through, including the two that
    /// are built as multipart elsewhere, so injecting here is what makes
    /// "every call is authenticated" true rather than "every call we
    /// remembered".
    ///
    /// Signed in, the bearer is our access token and the request gets an
    /// `X-Request-ID`, which the AI services meter by. A 401 renews the
    /// token once (one refresh for all requests that got it) and sends the
    /// request again with the same id: the 401 came before anything was
    /// counted; a second 401 ends the sign-in. Signed out, or
    /// in a build that offers no sign-in, the beta token goes as before.
    public func send(_ request: URLRequest) async throws -> Data {
        try await sendReturningStatus(request).data
    }

    /// `send`, with the 2xx status: some routes answer 200 or 201 (the
    /// sharing routes, ios #316).
    public func sendReturningStatus(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        try checked(await sendAnyStatus(request))
    }

    /// `send` without the status check: the answer, whatever its status,
    /// for a caller that reads its headers (the sharing routes'
    /// `Retry-After`, ios #316). Tokens, the 401 renewal and transport
    /// failures are handled as in `send`.
    public func sendAnyStatus(_ request: URLRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = request
        guard let userTokens, let token = try await userTokens.accessTokenIfSignedIn() else {
            if let betaToken {
                request.setValue("Bearer \(betaToken)", forHTTPHeaderField: "Authorization")
            }
            return try await exchange(request)
        }
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Request-ID")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await exchange(request)
        guard response.statusCode == 401 else { return (data, response) }
        let renewed = try await userTokens.renewAccessToken(after: token)
        request.setValue("Bearer \(renewed)", forHTTPHeaderField: "Authorization")
        let retried = try await exchange(request)
        // Refused with a token just renewed: the server no longer takes
        // this sign-in, which ends here, so the next action offers sign-in.
        // It is not the beta token's 401.
        guard retried.1.statusCode != 401 else {
            await userTokens.endSignIn(refused: renewed)
            throw AccountError.signedOut
        }
        return retried
    }

    private func exchange(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            switch (error as? URLError)?.code {
            case .timedOut: throw BackendError.timedOut
            case .notConnectedToInternet, .dataNotAllowed: throw BackendError.offline
            case .networkConnectionLost, .badServerResponse, .cannotParseResponse,
                 .cannotDecodeContentData, .cannotDecodeRawData:
                throw BackendError.answerLost
            default: throw BackendError.unreachable
            }
        }
        guard let http = response as? HTTPURLResponse else {
            throw BackendError.unreachable
        }
        return (data, http)
    }

    private func checked(_ answer: (Data, HTTPURLResponse)) throws -> (data: Data, status: Int) {
        let (data, http) = answer
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 429, let limit = AILimit(body: data) {
                throw BackendError.limitReached(limit)
            }
            let detail = data.isEmpty ? nil : String(data: data, encoding: .utf8)
            throw BackendError.server(status: http.statusCode, detail: detail)
        }
        return (data, http.statusCode)
    }
    /// POST `body` encoded as JSON, then decode the response body.
    /// `timeout` overrides URLSession's 60s default for endpoints that
    /// legitimately work longer (image generation).
    public func postJSON<Body: Encodable, Response: Decodable>(
        to url: URL,
        body: Body,
        timeout: TimeInterval? = nil
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        if let timeout {
            request.timeoutInterval = timeout
        }
        let data = try await send(request)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw BackendError.decoding
        }
    }
}
