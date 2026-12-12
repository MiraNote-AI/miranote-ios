import XCTest
@testable import MiraNoteKit

/// What /cutout answers about the picture itself (miranote-api #167):
/// nothing by the name given (404, a prompted cutout), or nothing that
/// stands out (422, a cutout with no prompt). Each reads as the app's own
/// words on the cutout, not as the status table's "status N".
final class CutoutErrorTests: XCTestCase {
    /// The image service's 422 details (miranote-api main.py).
    private static let noSubjectDetail = "nothing in that picture stands out to cut out; "
        + "name what to cut out, or try a different picture"
    private static let uncuttableDetail = "that picture could not be cut out; try a different one"

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    /// No on-device matte, so a cutout with no prompt goes to the server
    /// too.
    private func cutoutError(target: String?, status: Int, body: String) async -> Error? {
        StubURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
             Data(body.utf8))
        }
        let service = LiveImageStudioService(baseURL: URL(string: "http://localhost:8002")!,
                                             client: HTTPClient(session: StubURLProtocol.makeSession(),
                                                                betaToken: nil, userTokens: nil))
        do {
            _ = try await service.cutout(image: Data("img".utf8), target: target)
            return nil
        } catch {
            return error
        }
    }

    private func json(detail: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: ["detail": detail])) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    func testAPromptedCutoutThatFindsNothingSaysTryAnotherName() async {
        let error = await cutoutError(target: "the cat", status: 404,
                                      body: json(detail: "hybrid_sam: 'the cat' not found"))
        XCTAssertEqual(error as? CutoutError, .notFound)
        XCTAssertEqual(error?.localizedDescription, "Couldn't find that in this picture. Try naming it differently.")
    }

    func testACutoutOfAPictureWithNoSubjectSaysNameIt() async {
        let error = await cutoutError(target: nil, status: 422, body: json(detail: Self.noSubjectDetail))
        XCTAssertEqual(error as? CutoutError, .noSubject)
        XCTAssertEqual(error?.localizedDescription, "Nothing in this picture stands out to cut out. "
                       + "Name what to cut out, or try a different picture.")
    }

    /// The helper's other answers about the picture, and a detail this
    /// build has not met: the picture is the problem, so another one.
    func testACutoutOfAPictureTheServerCannotCutSaysTryAnother() async {
        for detail in [Self.uncuttableDetail, "a new answer about the picture"] {
            let error = await cutoutError(target: nil, status: 422, body: json(detail: detail))
            XCTAssertEqual(error as? CutoutError, .uncuttable, detail)
            XCTAssertEqual(error?.localizedDescription, "That picture couldn't be cut out. Try a different one.")
        }
    }

    /// Not answers about the picture: FastAPI's own 422 for a request it
    /// could not parse (a list of problems), and a 404 for a cutout with no
    /// prompt, which the server never sends. Both keep the status text.
    func testOtherCutoutFailuresKeepTheStatusText() async {
        let invalid = #"{"detail": [{"loc": ["body", "file"], "msg": "field required"}]}"#
        let unparsed = await cutoutError(target: nil, status: 422, body: invalid)
        XCTAssertEqual(unparsed as? BackendError, .server(status: 422, detail: invalid))

        let unnamed = await cutoutError(target: nil, status: 404, body: json(detail: "Not Found"))
        XCTAssertEqual(unnamed as? BackendError, .server(status: 404, detail: json(detail: "Not Found")))
    }

    /// The beta's report in #312: a prompted cutout the Vision helper could
    /// not do came back 503 and read as a used-up provider quota.
    func testAPromptedCutoutTheHelperCouldNotDoIsNotAQuota() async {
        let error = await cutoutError(target: "the mug", status: 503,
                                      body: json(detail: "vision matte failed: no foreground instances"))
        XCTAssertEqual(error?.localizedDescription,
                       "The AI server could not do that right now. Try again; if it keeps happening, tell the team.")
    }

    /// Said for /cutout only: the table every endpoint shares is unchanged.
    func testTheSharedStatusTableIsUnchanged() {
        for status in [404, 422] {
            XCTAssertEqual(BackendError.server(status: status, detail: json(detail: Self.noSubjectDetail))
                .errorDescription, "The server returned an error (status \(status)).")
        }
    }
}
