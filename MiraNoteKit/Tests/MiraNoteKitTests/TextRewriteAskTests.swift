import XCTest
@testable import MiraNoteKit

/// The chat box's Go while writing (#205 F6B): the block goes to the text
/// service's `/rewrite` with the writer's own words as the instruction
/// (miranote-api #126), and its failures reach the caption and the paywall
/// as Polish's do.
@MainActor
final class TextRewriteAskTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private func live() -> LiveTextTransformService {
        LiveTextTransformService(
            baseURL: URL(string: "http://localhost:8001")!,
            client: HTTPClient(session: StubURLProtocol.makeSession())
        )
    }

    private func coordinator(_ text: TextTransformService) -> MiraCanvasCoordinator {
        MiraCanvasCoordinator(text: text, chat: ScriptedChat(), workingDelay: .milliseconds(1), timeout: .seconds(5))
    }

    private static func answer(_ request: URLRequest, _ status: Int, _ body: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
    }

    func testGoSendsTheWordsAsTheInstruction() async throws {
        var sent: URLRequest?
        StubURLProtocol.handler = { request in
            sent = request
            return Self.answer(request, 200, #"{"original": "we walked", "rewritten": "We walked, warm."}"#)
        }
        let rewritten = try await coordinator(live()).rewriteText("we walked", asked: "make it warmer")

        XCTAssertEqual(rewritten, "We walked, warm.")
        XCTAssertEqual(sent?.httpMethod, "POST")
        XCTAssertEqual(sent?.url?.path, "/rewrite")
        XCTAssertEqual(sent?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent?.capturedBody ?? Data()) as? [String: Any])
        XCTAssertEqual(body["text"] as? String, "we walked")
        XCTAssertEqual(body["instruction"] as? String, "make it warmer")
        XCTAssertNil(body["context"], "no context is sent")
    }

    func testTheInstructionIsCappedAtTheServicesLimit() async throws {
        let rewritten = try await coordinator(ScriptedText())
            .rewriteText("we walked", asked: String(repeating: "a", count: 600))
        XCTAssertEqual(rewritten, "[\(String(repeating: "a", count: 500))] we walked")
    }

    /// The service counts the 500 in code points (Python's `len`): a thumbs
    /// up with a skin tone is one Character but two code points, so 300 of
    /// them would be refused with a 422 on every try. The cut keeps whole
    /// Characters: after one "a", 249 of them fit (499 code points).
    func testTheInstructionCapCountsCodePointsAndKeepsWholeCharacters() async throws {
        var sent: [String] = []
        StubURLProtocol.handler = { request in
            let body = (try? JSONSerialization.jsonObject(with: request.capturedBody ?? Data())) as? [String: Any]
            sent.append(body?["instruction"] as? String ?? "")
            return Self.answer(request, 200, #"{"original": "we walked", "rewritten": "ok"}"#)
        }
        let thumb = "\u{1F44D}\u{1F3FD}"
        _ = try await coordinator(live()).rewriteText("we walked", asked: String(repeating: thumb, count: 300))
        _ = try await coordinator(live()).rewriteText("we walked", asked: "a" + String(repeating: thumb, count: 300))

        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.first, String(repeating: thumb, count: 250), "500 code points, 250 whole thumbs")
        XCTAssertEqual(sent.last, "a" + String(repeating: thumb, count: 249), "never half a thumb")
        XCTAssertEqual(sent.last?.unicodeScalars.count, 499)
    }

    /// A block over the service's 3000 code points is not sent: the service
    /// would refuse it (422) on every try, so the caption says why instead
    /// of "try again". Exactly 3000 still goes. An accented letter written
    /// as e + combining acute is one Character but two code points.
    func testABlockOverTheServicesCapIsNotSent() async {
        var sent = 0
        StubURLProtocol.handler = { request in
            sent += 1
            return Self.answer(request, 200, #"{"original": "a", "rewritten": "ok"}"#)
        }
        for block in [String(repeating: "a", count: 3001), String(repeating: "e\u{301}", count: 1501)] {
            do {
                _ = try await coordinator(live()).rewriteText(block, asked: "make it shorter")
                XCTFail("expected a block of \(block.unicodeScalars.count) code points to be refused")
            } catch {
                XCTAssertEqual(error as? RewriteTooLong, RewriteTooLong(), "got \(error)")
                XCTAssertEqual(AIConsentError.message(for: error), "This block is too long for Mira to rewrite.")
            }
        }
        XCTAssertEqual(sent, 0, "nothing was sent")

        let rewritten = try? await coordinator(live())
            .rewriteText(String(repeating: "a", count: 3000), asked: "make it shorter")
        XCTAssertEqual(rewritten, "ok", "3000 is within the cap")
        XCTAssertEqual(sent, 1)
    }

    // MARK: Selected words (#238)

    /// Selected words over the service's 3000 code points are not sent to
    /// Go or to Clean up, and the caption says the selection is too long.
    func testASelectionOverTheCapIsNotSent() async {
        var sent = 0
        StubURLProtocol.handler = { request in
            sent += 1
            return Self.answer(request, 200, #"{"original": "a", "cleaned": "ok", "rewritten": "ok"}"#)
        }
        let around = TextSurroundings(before: "we walked until the ", after: " came on")
        for selection in [String(repeating: "a", count: 3001), String(repeating: "e\u{301}", count: 1501)] {
            var errors: [Error] = []
            do { _ = try await coordinator(live()).rewriteText(selection, asked: "warmer", around: around) } catch {
                errors.append(error)
            }
            do { _ = try await coordinator(live()).rewriteText(selection, mode: .clean, around: around) } catch {
                errors.append(error)
            }
            XCTAssertEqual(errors.count, 2, "\(selection.unicodeScalars.count) code points")
            for error in errors {
                XCTAssertEqual(error as? RewriteTooLong, RewriteTooLong(selection: true))
                XCTAssertEqual(AIConsentError.message(for: error),
                               "The selected words are too long for Mira to rewrite.")
            }
        }
        XCTAssertEqual(sent, 0, "nothing was sent")
    }

    /// The cap is on the selected words, not the block: a block over 3000
    /// code points with a short selection goes, its sides cut to 4000.
    func testABlockOverTheCapWithAShortSelectionIsSent() async throws {
        var bodies: [[String: Any]] = []
        StubURLProtocol.handler = { request in
            let body = try? JSONSerialization.jsonObject(with: request.capturedBody ?? Data())
            bodies.append(body as? [String: Any] ?? [:])
            return Self.answer(request, 200, #"{"original": "lights", "cleaned": "lights", "rewritten": "lamps"}"#)
        }
        let around = TextSurroundings(before: String(repeating: "a", count: 2500) + " ",
                                      after: " " + String(repeating: "b", count: 2500))
        let rewritten = try await coordinator(live()).rewriteText("lights", asked: "warmer", around: around)
        let cleaned = try await coordinator(live()).rewriteText("lights", mode: .clean, around: around)

        XCTAssertEqual(rewritten, "lamps")
        XCTAssertEqual(cleaned, "lights")
        XCTAssertEqual(bodies.count, 2)
        for body in bodies {
            XCTAssertEqual(body["text"] as? String, "lights")
            XCTAssertEqual((body["before"] as? String)?.count, 2501)
            XCTAssertEqual((body["after"] as? String)?.count, 2501)
        }
    }

    /// Guard: without a selection, Clean up has no cap, as today, and
    /// Expand's insert mode has none either.
    func testCleanUpOfAWholeBlockAndExpandHaveNoCap() async throws {
        var sent = 0
        StubURLProtocol.handler = { request in
            sent += 1
            return Self.answer(request, 200,
                               #"{"original": "a", "cleaned": "ok", "expanded": "a b. Ok. c.", "added": " Ok."}"#)
        }
        let block = String(repeating: "a", count: 3001)
        _ = try await coordinator(live()).rewriteText(block, mode: .clean)
        let insert = ExpandInsert(before: "a ", text: "b", untilInsert: ".", after: ". c.")
        let added = try await coordinator(live()).expandText(inserting: insert)
        XCTAssertEqual(added, " Ok.")
        let long = ExpandInsert(before: "", text: block, untilInsert: ".", after: ". c.")
        StubURLProtocol.handler = { request in
            sent += 1
            return Self.answer(request, 200, #"{"original": "a", "expanded": "\#(block). Ok. c.", "added": " Ok."}"#)
        }
        _ = try await coordinator(live()).expandText(inserting: long)
        XCTAssertEqual(sent, 3)
    }

    /// A used-up free allowance opens the paywall and says the limit, as
    /// a Polish chip's does.
    func testAQuota429OpensThePaywall() async {
        StubURLProtocol.handler = { request in
            Self.answer(request, 429, #"{"reason": "quota", "feature": "expand", "plan": "free", "limit": 10,"#
                + #" "resets_at": "2026-12-01T00:00:00+00:00"}"#)
        }
        let consent = AIConsent(defaults: UserDefaults(suiteName: "rewrite-\(UUID().uuidString)")!,
                                grantedByDefault: true)
        var shown: [AILimit] = []
        consent.limitReached = { shown.append($0) }
        let services = ServiceContainer(
            textTransform: live(), voiceTranscription: MockVoiceTranscriptionService(),
            stickerGeneration: MockStickerGenerationService(), styleTransfer: MockStyleTransferService()
        ).asking(consent)

        do {
            _ = try await coordinator(services.textTransform).rewriteText("tea", asked: "make it warmer")
            XCTFail("expected the limit")
        } catch {
            let free = AILimit(feature: "expand", plan: "free", resetsAt: Date(timeIntervalSince1970: 1_796_083_200))
            XCTAssertEqual(error as? BackendError, .limitReached(free))
            XCTAssertEqual(AIConsentError.message(for: error),
                           "You've reached the free limit for this. MiraNote Plus gives you more.")
            XCTAssertEqual(shown, [free], "the paywall opens")
        }
    }

    /// The model failing is an ordinary failure: the caption's retry line.
    func testAModelFailureIsAPlainFailure() async {
        StubURLProtocol.handler = { Self.answer($0, 502, #"{"detail": "model failed"}"#) }
        do {
            _ = try await coordinator(live()).rewriteText("tea", asked: "make it warmer")
            XCTFail("expected the failure")
        } catch {
            guard case .server(502, _) = error as? BackendError else { return XCTFail("got \(error)") }
            XCTAssertNil(AIConsentError.message(for: error), "the caption falls back to its retry line")
        }
    }

    // MARK: The account guard's 503 (miranote-api #112, #118)

    /// What a Polish chip (Expand) and the chat box's Go each fail with
    /// when the text service answers `status` and `body`.
    private func failures(status: Int, body: String) async -> [(path: String, error: Error?)] {
        StubURLProtocol.handler = { Self.answer($0, status, body) }
        var polish: Error?, go: Error?
        do { _ = try await coordinator(live()).rewriteText("tea", mode: .expand) } catch { polish = error }
        do { _ = try await coordinator(live()).rewriteText("tea", asked: "make it warmer") } catch { go = error }
        return [("Polish", polish), ("Go", go)]
    }

    /// The account guard's reason is the caption, on a Polish chip and on
    /// Go alike: trying again at once cannot get past it, so it is not the
    /// caption's "try again?" line (#236).
    func testTheAccountGuardsReasonIsTheCaption() async {
        let cases = [
            (#"{"reason": "accounts_unavailable", "detail": "sign-in service unavailable, try again shortly"}"#,
             "MiraNote's sign-in service isn't answering right now. Try again shortly."),
            (#"{"reason": "service_paused", "feature": "expand"}"#,
             "Mira has paused this for now. Try again later.")
        ]
        for (body, caption) in cases {
            for (path, error) in await failures(status: 503, body: body) {
                XCTAssertNotNil(error, "\(path): \(body)")
                XCTAssertEqual(error.flatMap(AIConsentError.message(for:)), caption, "\(path): \(body)")
            }
        }
    }

    /// A pause that says when it ends says that time, as the strip does.
    func testAPausedFeatureCaptionSaysWhenItIsBack() async {
        let body = #"{"reason": "service_paused", "feature": "expand", "resets_at": "2026-11-19T00:00:00+00:00"}"#
        for (path, error) in await failures(status: 503, body: body) {
            let caption = error.flatMap(AIConsentError.message(for:))
            XCTAssertTrue(caption?.hasPrefix("Mira has paused this for now. Try again after ") == true,
                          "\(path): \(String(describing: caption))")
        }
    }

    /// Any other 503 (the image provider's quota) is still an ordinary
    /// failure: the caption's retry line.
    func testAnyOther503KeepsTheRetryLine() async {
        for body in ["", #"{"detail": "quota"}"#] {
            for (path, error) in await failures(status: 503, body: body) {
                guard case .server(503, _) = error as? BackendError else {
                    return XCTFail("\(path): got \(String(describing: error))")
                }
                XCTAssertNil(error.flatMap(AIConsentError.message(for:)), "\(path): \(body)")
            }
        }
    }

    // MARK: The rewrite Go asked for, on the Polish row (H3A)

    func testARequestedRewriteShowsWithNoChipSelected() {
        var session = TextRewriteSession(original: "words")
        XCTAssertEqual(session.showRequested("Warm words.", of: "words"), "Warm words.")
        XCTAssertNil(session.selected, "no chip is selected for it (H3A)")
        XCTAssertEqual(session.shownText, "Warm words.")
        session.adopt(typed: "Warm words.")
        XCTAssertEqual(session.original, "words", "the binding echoing the request changes nothing")

        XCTAssertEqual(session.select(.original), "words", "Original reverts")
        XCTAssertEqual(session.selected, .original)
        XCTAssertNil(session.select(.clean), "Clean up can still be asked for")
    }

    func testARequestOfRetypedWordsIsDropped() {
        var session = TextRewriteSession(original: "words")
        session.adopt(typed: "other words")
        XCTAssertNil(session.showRequested("Warm words.", of: "words"))
        XCTAssertEqual(session.selected, .original)
        XCTAssertEqual(session.shownText, "other words")
    }

    func testTypingDropsTheRequestedRewrite() {
        var session = TextRewriteSession(original: "words")
        _ = session.showRequested("Warm words.", of: "words")
        session.adopt(typed: "Warm words. More")
        XCTAssertEqual(session.original, "Warm words. More")
        XCTAssertEqual(session.selected, .original)
        XCTAssertEqual(session.shownText, "Warm words. More")
    }
}
