import XCTest
@testable import MiraNoteKit

/// ios #166: a canvas turn says the app lands `add_text` (`page.can`), and
/// the server's add_text calls come back as `TextAddition`s, in order.
final class LiveChatServiceAddTextTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private func service() -> LiveChatService {
        LiveChatService(
            baseURL: URL(string: "http://localhost:8003")!,
            client: HTTPClient(session: StubURLProtocol.makeSession())
        )
    }

    private func sentBody(_ request: URLRequest) -> [String: Any] {
        let object = try? JSONSerialization.jsonObject(with: request.capturedBody ?? Data())
        return object as? [String: Any] ?? [:]
    }

    private var canvasMap: PageMap {
        PageMap.build(from: Memory(items: []), canvasWidth: 393).map
    }

    private func canned(_ json: String) {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
            )!
            return (response, Data(json.utf8))
        }
    }

    private func canvasReply(_ trace: String) async throws -> ChatReply {
        canned(#"{"session_id":"s","reply":"There.","tool_trace":["# + trace + "]}")
        return try await service().reply(
            to: "write something", sessionID: nil, notes: [],
            page: PageContext(map: canvasMap, image: nil)
        )
    }

    func testACanvasTurnDeclaresThatTheAppLandsAddText() async throws {
        var sent: [String: Any] = [:]
        StubURLProtocol.handler = { request in
            sent = self.sentBody(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"session_id":"s","reply":"ok","tool_trace":[]}"#.utf8))
        }
        _ = try await service().reply(
            to: "add a title", sessionID: nil, notes: [], page: PageContext(map: canvasMap, image: nil)
        )
        XCTAssertEqual((sent["page"] as? [String: Any])?["can"] as? [String], ["add_text"])
    }

    func testAddTextIsReadWithItsRoleAndPlace() async throws {
        let reply = try await canvasReply(
            #"{"name":"add_text","args":{"text":"Mist over the water.","role":"caption","below":"p1"}}"#
        )
        XCTAssertEqual(reply.textAdditions, [TextAddition(text: "Mist over the water.", role: .caption, below: "p1")])
    }

    func testAddTextWithoutRoleOrPlaceIsPlainTextWithNoAnchor() async throws {
        let reply = try await canvasReply(#"{"name":"add_text","args":{"text":"A calm morning."}}"#)
        XCTAssertEqual(reply.textAdditions, [TextAddition(text: "A calm morning.", role: .text, below: nil)])
    }

    func testAnUnknownRoleOrABlankPlaceIsPlainTextWithNoAnchor() async throws {
        let reply = try await canvasReply(
            #"{"name":"add_text","args":{"text":"Lake Days","role":"headline","below":" "}}"#
        )
        XCTAssertEqual(reply.textAdditions, [TextAddition(text: "Lake Days", role: .text, below: nil)])
    }

    func testSeveralAdditionsKeepTheirOrderAndBlankOnesAreDropped() async throws {
        let reply = try await canvasReply("""
        {"name":"look_at_page","args":{}},
        {"name":"add_text","args":{"text":"Lake Days","role":"title"}},
        {"name":"add_text","args":{"text":"  "}},
        {"name":"add_text","args":{"text":"First light on the pier.","role":"caption","below":"p1"}},
        {"name":"add_text","args":{"text":"We rowed until the mist lifted.","role":"text"}}
        """)
        XCTAssertEqual(reply.textAdditions.map(\.text),
                       ["Lake Days", "First light on the pier.", "We rowed until the mist lifted."])
        XCTAssertEqual(reply.textAdditions.map(\.role), [.title, .caption, .text])
    }

    func testAddTextAndEditPageInOneTurnAreBothRead() async throws {
        let reply = try await canvasReply("""
        {"name":"edit_page","args":{"changes":[{"id":"t1","y":20}]}},
        {"name":"add_text","args":{"text":"Mist over the water.","below":"p1"}}
        """)
        XCTAssertEqual(reply.textAdditions.count, 1)
        XCTAssertEqual(reply.pageEdits.count, 1)
        XCTAssertEqual(reply.pageEdits.first?.handle, "t1")
    }

    func testATurnWithoutAddTextHasNoAdditions() async throws {
        let reply = try await canvasReply(
            #"{"name":"create_note","args":{"title":"Noodle night","body":"Warm broth."}}"#
        )
        XCTAssertTrue(reply.textAdditions.isEmpty)
        XCTAssertNotNil(reply.pageDraft, "create_note still lands through landedDraft (older servers)")
    }
}
