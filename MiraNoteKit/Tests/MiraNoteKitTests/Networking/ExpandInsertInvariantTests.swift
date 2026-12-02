import XCTest
@testable import MiraNoteKit

/// Expand with words selected (#238 E3) never changes the writer's words:
/// the answer counts only if `expanded` is exactly the block as sent with
/// `added` at the insert point (`head + added + tail`), byte for byte, and
/// `added` holds words. Anything else throws, so nothing is shown and the
/// caption gives today's "try again" line.
@MainActor
final class ExpandInsertInvariantTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private let insert = ExpandInsert(
        before: "Lunch with ", text: "Mei", untilInsert: " by the river.",
        after: " by the river. The ducks were loud."
    )
    private let head = "Lunch with Mei by the river."
    private let tail = " The ducks were loud."

    private func coordinator() -> MiraCanvasCoordinator {
        let live = LiveTextTransformService(
            baseURL: URL(string: "http://localhost:8001")!,
            client: HTTPClient(session: StubURLProtocol.makeSession())
        )
        return MiraCanvasCoordinator(
            text: live, chat: ScriptedChat(), workingDelay: .milliseconds(1), timeout: .seconds(5)
        )
    }

    /// The service answering `expanded` and `added` (nil: no `added` key).
    private func answer(expanded: String, added: String?) {
        var object: [String: String] = ["original": head + tail, "expanded": expanded]
        object["added"] = added
        let data = try? JSONSerialization.data(withJSONObject: object)
        StubURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data ?? Data())
        }
    }

    private func assertFails(_ message: String, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            let added = try await coordinator().expandText(inserting: insert)
            XCTFail("\(message): got \(added)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? BackendError, .decoding, message, file: file, line: line)
            XCTAssertNil(AIConsentError.message(for: error), "the caption's retry line", file: file, line: line)
        }
    }

    func testTheBlockWithTheAdditionAtTheInsertPointCounts() async throws {
        answer(expanded: head + " It felt like old times." + tail, added: " It felt like old times.")
        let added = try await coordinator().expandText(inserting: insert)
        XCTAssertEqual(added, " It felt like old times.")
    }

    func testAChangedWordBeforeOrAfterFails() async {
        answer(expanded: "Lunch with May by the river. It felt like old times." + tail,
               added: " It felt like old times.")
        await assertFails("a word before the insert point changed")
        answer(expanded: head + " It felt like old times. The ducks were noisy.", added: " It felt like old times.")
        await assertFails("a word after the insert point changed")
    }

    func testTheAdditionElsewhereFails() async {
        answer(expanded: head + tail + " It felt like old times.", added: " It felt like old times.")
        await assertFails("the addition at the block's end")
        answer(expanded: head + " It felt like old times." + tail, added: " It felt like the old times.")
        await assertFails("`added` is not what was inserted")
    }

    /// Byte for byte: Swift's `==` takes e + combining acute for the
    /// precomposed letter, but the service must give back what it got.
    func testANormalizedBlockFails() async {
        let decomposed = ExpandInsert(before: "Cafe\u{301} with ", text: "Mei", untilInsert: ".", after: ". Then home.")
        let precomposed = "Caf\u{E9} with Mei. It was warm. Then home."
        XCTAssertEqual(precomposed, decomposed.head + " It was warm." + decomposed.tail, "Swift calls them equal")
        answer(expanded: precomposed, added: " It was warm.")
        do {
            _ = try await coordinator().expandText(inserting: decomposed)
            XCTFail("a normalized block counted")
        } catch {
            XCTAssertEqual(error as? BackendError, .decoding)
        }
    }

    func testAnEmptyOrMissingAdditionFails() async {
        answer(expanded: head + tail, added: "")
        await assertFails("empty")
        answer(expanded: head + "  " + tail, added: "  ")
        await assertFails("only spaces")
        answer(expanded: head + " It felt like old times." + tail, added: nil)
        await assertFails("no `added`: a server that ignored the fields")
    }

    /// `before` and `after` cut to 4000 code points: the check is against
    /// what was sent, and the app splices into its full block.
    func testTheCheckIsAgainstWhatWasSent() async throws {
        let long = String(repeating: "a", count: 5000) + ". "
        let cut = ExpandInsert(before: long + "Lunch with ", text: "Mei", untilInsert: " by the river.",
                               after: " by the river. The ducks were loud.")
        XCTAssertEqual(cut.before.unicodeScalars.count, 4000)
        answer(expanded: cut.head + " It felt like old times." + cut.tail, added: " It felt like old times.")
        let added = try await coordinator().expandText(inserting: cut)
        XCTAssertEqual(added, " It felt like old times.")
    }
}
