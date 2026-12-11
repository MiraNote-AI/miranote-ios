import XCTest
@testable import MiraNoteKit

final class LiveVoiceTranscriptionServiceTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    // contextProvider: { nil } keeps these tests off the real, disk-backed
    // DictationContextStore.shared -- otherwise whatever it happens to
    // hold on this machine would leak into the captured body. The upload
    // is injected on, as a build that turns it on has it: these tests are
    // about what it sends, never about the build's own setting.
    private func service(language: String = "en") -> LiveVoiceTranscriptionService {
        LiveVoiceTranscriptionService(
            baseURL: URL(string: "http://localhost:8005")!,
            client: HTTPClient(session: StubURLProtocol.makeSession()),
            language: language,
            uploadsContext: true,
            contextProvider: { nil }
        )
    }

    func testUploadsMultipartToTranscribeWithExpectedQuery() async throws {
        var url: URL?
        var contentType: String?
        var bodyString: String?
        StubURLProtocol.handler = { request in
            url = request.url
            contentType = request.value(forHTTPHeaderField: "Content-Type")
            bodyString = request.capturedBody.flatMap { String(data: $0, encoding: .ascii) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"hello","corrected_text":"Hello."}"#.utf8))
        }

        _ = try await service().transcribe(audio: Data("AUDIODATA".utf8), filename: "recording.m4a")

        let components = try XCTUnwrap(url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        XCTAssertEqual(components.path, "/transcribe")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        XCTAssertEqual(query["correct"], "true")
        XCTAssertEqual(query["with_emotion"], "false")
        XCTAssertEqual(query["lang"], "en")

        XCTAssertTrue(contentType?.contains("multipart/form-data; boundary=") ?? false)
        let body = try XCTUnwrap(bodyString)
        XCTAssertTrue(
            body.contains(#"name="file"; filename="recording.m4a""#),
            "multipart must carry the file field + filename"
        )
        XCTAssertTrue(body.contains("AUDIODATA"), "multipart must carry the audio bytes")
    }

    // The service's own default must be auto: a hardcoded language
    // garbles dictation in the other one (the lang=en regression).
    func testDefaultLanguageIsAuto() async throws {
        var url: URL?
        StubURLProtocol.handler = { request in
            url = request.url
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"hello","corrected_text":null}"#.utf8))
        }

        let service = LiveVoiceTranscriptionService(
            baseURL: URL(string: "http://localhost:8005")!,
            client: HTTPClient(session: StubURLProtocol.makeSession()),
            contextProvider: { nil }
        )
        _ = try await service.transcribe(audio: Data("x".utf8), filename: "r.m4a")

        XCTAssertTrue(url?.query?.contains("lang=auto") ?? false, "got \(url?.query ?? "nil")")
    }

    func testReturnsCorrectedTextWhenPresent() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"helo","corrected_text":"Hello."}"#.utf8))
        }
        let result = try await service().transcribe(audio: Data("x".utf8), filename: "r.m4a")
        XCTAssertEqual(result, "Hello.")
    }

    func testFallsBackToRawTextWhenCorrectionIsNull() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"raw only","corrected_text":null}"#.utf8))
        }
        let result = try await service().transcribe(audio: Data("x".utf8), filename: "r.m4a")
        XCTAssertEqual(result, "raw only")
    }

    func testContextFieldCarriesTheProvidedLexiconAndCorrections() async throws {
        var bodyString: String?
        StubURLProtocol.handler = { request in
            bodyString = request.capturedBody.flatMap { String(data: $0, encoding: .utf8) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"hi","corrected_text":null}"#.utf8))
        }
        let context = TranscriptionContext(hotwords: ["MiraNote"], corrections: [.init(from: "TJ", to: "Trader Joe's")])
        let service = LiveVoiceTranscriptionService(
            baseURL: URL(string: "http://localhost:8005")!,
            client: HTTPClient(session: StubURLProtocol.makeSession()),
            uploadsContext: true,
            contextProvider: { context }
        )
        _ = try await service.transcribe(audio: Data("x".utf8), filename: "r.m4a")

        let body = try XCTUnwrap(bodyString)
        XCTAssertTrue(body.contains(#"name="context""#), "must carry a context field")
        XCTAssertTrue(body.contains(#""hotwords":["MiraNote"]"#), "got \(body)")
        XCTAssertTrue(body.contains(#""from":"TJ""#) && body.contains(#""to":"Trader Joe's""#), "got \(body)")
    }

    func testHistoryIsSentInTheContextField() async throws {
        var bodyString: String?
        StubURLProtocol.handler = { request in
            bodyString = request.capturedBody.flatMap { String(data: $0, encoding: .utf8) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"hi","corrected_text":null}"#.utf8))
        }
        _ = try await service().transcribe(audio: Data("x".utf8), filename: "r.m4a", history: "Lunch at Joe's.")

        let body = try XCTUnwrap(bodyString)
        XCTAssertTrue(body.contains(#""history":"Lunch at Joe's.""#), "got \(body)")
    }

    func testCleanTextGoesThroughTheChooserWithTheRawText() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"um I went","corrected_text":null,"clean_text":"I went"}"#.utf8))
        }
        let seen = SeenTexts()
        let service = LiveVoiceTranscriptionService(
            baseURL: URL(string: "http://localhost:8005")!,
            client: HTTPClient(session: StubURLProtocol.makeSession()),
            contextProvider: { nil },
            textChooser: { raw, clean in
                await seen.record(raw, clean)
                return clean ?? raw
            }
        )
        let result = try await service.transcribe(audio: Data("x".utf8), filename: "r.m4a")
        XCTAssertEqual(result, "I went")
        let pairs = await seen.pairs
        XCTAssertEqual(pairs.first?.0, "um I went")
        XCTAssertEqual(pairs.first?.1, "I went")
    }

    func testNoCleanTextShowsTheCorrectedTextAsBefore() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"helo","corrected_text":"Hello.","clean_text":null}"#.utf8))
        }
        let result = try await service().transcribe(audio: Data("x".utf8), filename: "r.m4a")
        XCTAssertEqual(result, "Hello.")
    }

    func testNoContextFieldWhenTheProviderHasNothingToSend() async throws {
        var bodyString: String?
        StubURLProtocol.handler = { request in
            bodyString = request.capturedBody.flatMap { String(data: $0, encoding: .utf8) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"raw_text":"hi","corrected_text":null}"#.utf8))
        }
        let service = LiveVoiceTranscriptionService(
            baseURL: URL(string: "http://localhost:8005")!,
            client: HTTPClient(session: StubURLProtocol.makeSession()),
            uploadsContext: true,
            contextProvider: { nil }
        )
        _ = try await service.transcribe(audio: Data("x".utf8), filename: "r.m4a")

        let body = try XCTUnwrap(bodyString)
        XCTAssertFalse(body.contains(#"name="context""#), "nothing to send means no field at all")
    }

    func testServerErrorPropagatesAsBackendError() async {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"detail":"Audio too small"}"#.utf8))
        }
        do {
            _ = try await service().transcribe(audio: Data("x".utf8), filename: "r.m4a")
            XCTFail("expected an error")
        } catch let error as BackendError {
            guard case .server(let status, _) = error else { return XCTFail("expected .server, got \(error)") }
            XCTAssertEqual(status, 422)
        } catch {
            XCTFail("expected BackendError, got \(error)")
        }
    }
}

private actor SeenTexts {
    var pairs: [(String, String?)] = []
    func record(_ raw: String, _ clean: String?) { pairs.append((raw, clean)) }
}
