import XCTest
@testable import MiraNoteKit

/// ios #322: routes 19 and 20 and the sync's `blocked_user_ids` through
/// the live client, as api #187 and #188 take and answer them.
extension SharingAPITests {
    /// Route 19's body as api #187 and #188 take it: a member's report of
    /// a person names the collection and the person; a link holder's sends
    /// only the token, with no `collection_id` key at all.
    func testAReportSendsTheMemberBodyOrTheLinkOnlyBody() async throws {
        let collection = UUID()
        let reportID = UUID()
        let answer = #"{"report_id": "\#(reportID.uuidString.lowercased())"}"#
        let sent = try await api(202, answer).report(
            SharedReport(collectionID: collection, userID: "u3", reason: .harassment, note: "  Mean words.\n "))
        XCTAssertEqual(sent, reportID)
        XCTAssertEqual(seen.map { "\($0.method) \($0.path)" }, ["POST /shared/reports"])
        XCTAssertEqual(Set(seen[0].body.keys), ["collection_id", "user_id", "reason", "note"])
        XCTAssertEqual(seen[0].body["collection_id"] as? String, collection.uuidString)
        XCTAssertEqual(seen[0].body["user_id"] as? String, "u3")
        XCTAssertEqual(seen[0].body["reason"] as? String, "harassment")
        XCTAssertEqual(seen[0].body["note"] as? String, "Mean words.", "trimmed")

        let token = "Xb3kQ9-r_T0aZ8mNpL2vW7yH4cD6eF1gJ5uK0oS3tA9"
        _ = try await api(202, answer).report(SharedReport(linkToken: token, reason: .sexual, note: " \n "))
        XCTAssertEqual(Set(seen[1].body.keys), ["link_token", "reason"], "no collection_id, and no empty note")
        XCTAssertEqual(seen[1].body["link_token"] as? String, token)
        XCTAssertEqual(seen[1].body["reason"] as? String, "sexual")
        XCTAssertEqual(SharedReportReason.allCases.map(\.rawValue),
                       ["spam", "sexual", "harassment", "violence", "other"], "self_harm is not offered in v0")
    }

    func testUnblockAndTheBlockedListUseTheirRoutes() async throws {
        let api = api(200, #"{"blocks": [{"user_id": "u4", "display_name": "Sam"}, "#
                      + #"{"user_id": "u3", "display_name": null}]}"#)
        try await api.unblock("u3")
        let blocks = try await api.blocks()
        XCTAssertEqual(seen.map { "\($0.method) \($0.path)" }, ["DELETE /shared/blocks/u3", "GET /shared/blocks"])
        XCTAssertEqual(blocks, [BlockedUser(userID: "u4", displayName: "Sam"),
                                BlockedUser(userID: "u3", displayName: nil)])
    }

    /// api #176's `blocked_user_ids`; an answer without it says nothing.
    func testTheSyncReadsWhomTheWriterBlocked() async throws {
        let blocked = try await api(200, #"{"collections": [], "removed": [], "blocked_user_ids": ["u3", "u4"]}"#)
            .sync(cursors: [:])
        XCTAssertEqual(blocked.blockedUserIDs, ["u3", "u4"])
        let silent = try await api(200, #"{"collections": [], "removed": []}"#).sync(cursors: [:])
        XCTAssertNil(silent.blockedUserIDs)
    }

    /// Route 19's refusals (api #187), in the writer's terms.
    func testAReportsRefusalsReadAsTheSheetSaysThem() async {
        func refusal(_ status: Int, _ body: String, headers: [String: String]? = nil) async -> SharingError? {
            do {
                _ = try await api(status, body, headers: headers).report(SharedReport(linkToken: "t", reason: .spam))
                return nil
            } catch {
                return error as? SharingError
            }
        }
        let limited = await refusal(429, #"{"reason": "rate_limited"}"#, headers: ["Retry-After": "86400"])
        XCTAssertEqual(limited, .rateLimited(retryAfter: 86400))
        XCTAssertEqual(limited.map(SharingProblem.init), .rateLimited)
        let suspended = await refusal(403, #"{"reason": "suspended", "detail": "Your sharing is suspended."}"#)
        XCTAssertEqual(suspended.map(SharingProblem.init), .suspended)
        let note = await refusal(422, #"{"reason": "invalid_note"}"#)
        XCTAssertEqual(note, .refused(status: 422, reason: .invalidNote, detail: nil))
        XCTAssertEqual(note.map(SharingProblem.init), .failed)
        XCTAssertEqual(SharingReason.invalidReason.code, "invalid_reason")
        XCTAssertEqual(SharingProblem(SharingFailure(status: 403, reason: "suspended")), .suspended)
    }
}
