import XCTest
@testable import MiraNoteKit

final class LiveTextTransformServiceTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private func service() -> LiveTextTransformService {
        LiveTextTransformService(
            baseURL: URL(string: "http://localhost:8001")!,
            client: HTTPClient(session: StubURLProtocol.makeSession())
        )
    }

    private func sentText(_ request: URLRequest) -> String? {
        let object = try? JSONSerialization.jsonObject(with: request.capturedBody ?? Data()) as? [String: Any]
        return object?["text"] as? String
    }

    func testCleanPostsToCleanWithBodyAndReturnsCleanedField() async throws {
        var path: String?
        var text: String?
        StubURLProtocol.handler = { request in
            path = request.url?.path
            text = self.sentText(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"original":"hi","cleaned":"Hi."}"#.utf8))
        }
        let result = try await service().transform("hi", mode: .clean)
        XCTAssertEqual(path, "/clean")
        XCTAssertEqual(text, "hi")
        XCTAssertEqual(result, "Hi.")
    }

    func testExpandPostsToExpandAndReturnsExpandedField() async throws {
        var path: String?
        StubURLProtocol.handler = { request in
            path = request.url?.path
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"original":"a","expanded":"a and more"}"#.utf8))
        }
        let result = try await service().transform("a", mode: .expand)
        XCTAssertEqual(path, "/expand")
        XCTAssertEqual(result, "a and more")
    }

    func testPolishPostsToPolishAndReturnsPolishedField() async throws {
        var path: String?
        StubURLProtocol.handler = { request in
            path = request.url?.path
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"original":"a","polished":"A."}"#.utf8))
        }
        let result = try await service().transform("a", mode: .polish)
        XCTAssertEqual(path, "/polish")
        XCTAssertEqual(result, "A.")
    }

    func testShortenPostsToShortenAndReturnsShortenedField() async throws {
        var path: String?
        StubURLProtocol.handler = { request in
            path = request.url?.path
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"original":"a long note","shortened":"a note","target":"50%"}"#.utf8))
        }
        let result = try await service().transform("a long note", mode: .shorten)
        XCTAssertEqual(path, "/shorten")
        XCTAssertEqual(result, "a note")
    }

    func testServerErrorPropagatesAsBackendError() async {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"detail":"LLM call failed"}"#.utf8))
        }
        do {
            _ = try await service().transform("a", mode: .clean)
            XCTFail("expected an error")
        } catch let error as BackendError {
            guard case .server(let status, _) = error else { return XCTFail("expected .server, got \(error)") }
            XCTAssertEqual(status, 502)
        } catch {
            XCTFail("expected BackendError, got \(error)")
        }
    }

    // MARK: Selected words (#238)

    private static func answer(_ request: URLRequest, _ body: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
    }

    private func body(_ request: URLRequest?) throws -> [String: String] {
        let object = try JSONSerialization.jsonObject(with: request?.capturedBody ?? Data())
        return try XCTUnwrap(object as? [String: String], "every field is a string")
    }

    private let around = TextSurroundings(before: "we walked until the ", after: " came on")

    func testAScopedCleanUpPostsTheWordsAroundTheSelection() async throws {
        var sent: URLRequest?
        StubURLProtocol.handler = { request in
            sent = request
            return Self.answer(request, #"{"original": "lihgts", "cleaned": "lights"}"#)
        }
        let result = try await service().transform("lihgts", mode: .clean, around: around)
        XCTAssertEqual(result, "lights")
        XCTAssertEqual(sent?.url?.path, "/clean")
        XCTAssertEqual(try body(sent), ["text": "lihgts", "before": "we walked until the ", "after": " came on"])
    }

    func testAScopedRewritePostsTheInstructionAndTheWordsAround() async throws {
        var sent: URLRequest?
        StubURLProtocol.handler = { request in
            sent = request
            return Self.answer(request, #"{"original": "lights", "rewritten": "streetlamps"}"#)
        }
        let result = try await service().rewrite("lights", instruction: "warmer", around: around)
        XCTAssertEqual(result, "streetlamps")
        XCTAssertEqual(sent?.url?.path, "/rewrite")
        XCTAssertEqual(try body(sent), [
            "text": "lights", "instruction": "warmer", "before": "we walked until the ", "after": " came on"
        ])
    }

    /// A selection touching the block's start or end still sends both
    /// fields: an empty one says where the block ends.
    func testAnEmptySideIsSent() async throws {
        var sent: URLRequest?
        StubURLProtocol.handler = { request in
            sent = request
            return Self.answer(request, #"{"original": "we walked", "cleaned": "We walked"}"#)
        }
        _ = try await service().transform("we walked", mode: .clean,
                                          around: TextSurroundings(before: "", after: " until dark."))
        XCTAssertEqual(try body(sent), ["text": "we walked", "before": "", "after": " until dark."])
    }

    func testExpandInsertPostsTheSplitAndReturnsAdded() async throws {
        var sent: URLRequest?
        StubURLProtocol.handler = { request in
            sent = request
            return Self.answer(request, #"""
            {"original": "Lunch with Mei by the river. The ducks were loud.",
             "expanded": "Lunch with Mei by the river. It felt like old times. The ducks were loud.",
             "added": " It felt like old times."}
            """#)
        }
        let insert = ExpandInsert(before: "Lunch with ", text: "Mei", untilInsert: " by the river.",
                                  after: " by the river. The ducks were loud.")
        let added = try await service().expand(inserting: insert)
        XCTAssertEqual(added, " It felt like old times.")
        XCTAssertEqual(sent?.url?.path, "/expand")
        XCTAssertEqual(try body(sent), [
            "text": "Mei", "before": "Lunch with ", "until_insert": " by the river.",
            "after": " by the river. The ducks were loud."
        ])
    }

    /// Guard: without words selected, every route gets today's body, byte
    /// for byte, and nothing about a selection.
    func testUnscopedCallsPostTodaysBodies() async throws {
        var bodies: [String: [String]] = [:]
        StubURLProtocol.handler = { request in
            let body = request.capturedBody.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
            bodies[request.url?.path ?? "", default: []].append(body)
            return Self.answer(request, #"""
            {"original": "hi", "cleaned": "c", "expanded": "e", "polished": "p", "shortened": "s", "rewritten": "r"}
            """#)
        }
        for mode in TextTransformMode.allCases {
            _ = try await service().transform("hi", mode: mode)
            _ = try await service().transform("hi", mode: mode, around: nil)
        }
        _ = try await service().rewrite("hi", instruction: "warmer")
        _ = try await service().rewrite("hi", instruction: "warmer", around: nil)

        for path in ["/clean", "/expand", "/polish", "/shorten"] {
            XCTAssertEqual(bodies[path], [#"{"text":"hi"}"#, #"{"text":"hi"}"#], path)
        }
        let rewrites = try XCTUnwrap(bodies["/rewrite"])
        XCTAssertEqual(rewrites.count, 2)
        for rewrite in rewrites {
            XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(rewrite.utf8)) as? [String: String],
                           ["text": "hi", "instruction": "warmer"])
        }
    }

    /// Polish, Shorten and Expand take whole blocks (design Q2): with
    /// words around, nothing is sent.
    func testOnlyCleanUpTakesSelectedWords() async {
        var sent = 0
        StubURLProtocol.handler = { request in
            sent += 1
            return Self.answer(request, #"{"original": "a", "expanded": "a", "polished": "a", "shortened": "a"}"#)
        }
        for mode in [TextTransformMode.expand, .polish, .shorten] {
            do {
                _ = try await service().transform("lights", mode: mode, around: around)
                XCTFail("\(mode) took selected words")
            } catch {
                XCTAssertEqual(error as? SelectedWordsUnsupported, SelectedWordsUnsupported(mode: mode))
            }
        }
        XCTAssertEqual(sent, 0)
    }

    /// An empty replacement would delete the selected words: a failure.
    func testAnEmptyReplacementForSelectedWordsFails() async {
        StubURLProtocol.handler = {
            Self.answer($0, #"{"original": "lights", "cleaned": " ", "rewritten": ""}"#)
        }
        do {
            _ = try await service().transform("lights", mode: .clean, around: around)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? BackendError, .decoding)
        }
        do {
            _ = try await service().rewrite("lights", instruction: "warmer", around: around)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? BackendError, .decoding)
        }
    }
}
