import XCTest
@testable import MiraNoteKit

/// A 503 says which one it is in its body (#312): the image service is
/// busy (its provider's quota or its queue), the AI gate cannot reach the
/// accounts service, a feature is paused for its daily budget, or it is
/// something else -- the Vision helper down, a page from Cloudflare or the
/// tunnel. Each body goes through the client signed out (the beta token)
/// and signed in, and is read as the words a screen shows. None of them
/// reads as the image provider's used-up quota.
@MainActor
final class ServiceUnavailableMessageTests: XCTestCase {
    /// The image service's 503 for a spent provider quota or a full queue:
    /// `QUOTA_DETAIL` in miranote-api `poc/image-generation/main.py`.
    private static let busyDetail = "image generation is busy right now; wait a moment and try again"
    private static let busy = "Mira is busy right now. Wait a moment and try again."
    private static let neutral = "The AI server could not do that right now. "
        + "Try again; if it keeps happening, tell the team."

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    nonisolated private static func answer(_ request: URLRequest, _ body: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
    }

    /// The words a request answered 503 with `body` fails with, signed out
    /// and signed in.
    private func messages(for body: String) async -> [(client: String, message: String?)] {
        StubURLProtocol.handler = { Self.answer($0, body) }
        let tokens = AccountTokens(accessToken: "access-1", refreshToken: "refresh-1", userID: "user-1",
                                   accessExpiresAt: Date().addingTimeInterval(3600))
        let account = Account(store: InMemoryTokenStore(tokens), api: FakeAccountsAPI(), apple: FakeApple())
        let clients = [
            ("signed out", HTTPClient(session: StubURLProtocol.makeSession(), betaToken: "beta", userTokens: nil)),
            ("signed in", HTTPClient(session: StubURLProtocol.makeSession(), betaToken: "beta", userTokens: account))
        ]
        var result: [(client: String, message: String?)] = []
        for (name, client) in clients {
            var request = URLRequest(url: URL(string: "http://localhost:8000/cutout")!)
            request.httpMethod = "POST"
            do {
                _ = try await client.send(request)
                result.append((name, nil))
            } catch {
                result.append((name, error.localizedDescription))
            }
        }
        return result
    }

    private func assert503(_ bodies: [String], reads expected: String,
                           file: StaticString = #filePath, line: UInt = #line) async {
        for body in bodies {
            for (client, message) in await messages(for: body) {
                XCTAssertEqual(message, expected, "\(client): \(body)", file: file, line: line)
            }
        }
    }

    /// The image service's quota or queue, in FastAPI's `detail` shape and
    /// in /stylize's `reason` shape: busy, so a moment's wait is the fix.
    func testTheImageServiceBusySaysWaitAMoment() async {
        await assert503([
            #"{"detail": "\#(Self.busyDetail)"}"#,
            #"{"status": "error", "reason": "busy", "message": "\#(Self.busyDetail)"}"#
        ], reads: Self.busy)
    }

    func testTheAccountsServiceDownSaysTryShortly() async {
        let body = #"{"reason": "accounts_unavailable", "detail": "sign-in service unavailable, try again shortly"}"#
        await assert503([body], reads: "MiraNote's sign-in service isn't answering right now. Try again shortly.")
    }

    /// With `resets_at`, the time it is back, in the phone's time
    /// (AccountGuardMessageTests checks the time itself); without, later.
    func testAPausedFeatureSaysItIsPaused() async {
        let timed = #"{"reason": "service_paused", "feature": "image_edit", "resets_at": "2026-12-13T00:00:00+00:00","#
            + #" "detail": "this feature is paused for today, try again later"}"#
        for (client, message) in await messages(for: timed) {
            XCTAssertTrue(message?.hasPrefix("Mira has paused this for now. Try again after ") == true,
                          "\(client): \(String(describing: message))")
            XCTAssertFalse(message?.hasSuffix("later.") ?? true, client)
        }
        await assert503([#"{"reason": "service_paused", "feature": "image_edit", "detail": "paused"}"#],
                        reads: "Mira has paused this for now. Try again later.")
    }

    /// A JSON body that names nothing the app knows: the Vision helper
    /// down, a detail or reason this build has not met. Neutral, with no
    /// guess at the cause.
    func testAnyOtherJSONBodyIsNeutral() async {
        await assert503([
            #"{"detail": "vision matte helper did not start: no handshake"}"#,
            #"{"detail": "vision matte failed: no foreground instances"}"#,
            #"{"detail": "quota"}"#,
            #"{"reason": "some_new_reason", "detail": "not yet known"}"#,
            "{}",
            #"["busy"]"#
        ], reads: Self.neutral)
    }

    /// No JSON at all: an empty body, or Cloudflare's or the tunnel's page.
    func testANonJSONBodyIsNeutral() async {
        await assert503([
            "",
            "error code: 503",
            "<html><head><title>503 Service Unavailable</title></head><body>busy</body></html>"
        ], reads: Self.neutral)
    }
}
