import Foundation

/// Live `VoiceTranscriptionService`: uploads recorded audio to the voice-to-text
/// POC and returns the transcript. Query params: correct=true,
/// with_emotion=false, and lang defaults to "auto" -- the server decodes
/// zh and en and keeps the one Whisper scored higher, so dictation works
/// whichever language the speaker uses (a hardcoded language garbles the
/// other one).
public struct LiveVoiceTranscriptionService: VoiceTranscriptionService {
    private let baseURL: URL
    private let client: HTTPClient
    private let language: String
    /// A cached read of the on-device lexicon and corrections (the
    /// per-user context); defaults to the real on-device store.
    private let contextProvider: @Sendable () async -> TranscriptionContext?

    public init(
        baseURL: URL = MiraNoteConfig.Backend.voiceBaseURL,
        client: HTTPClient = HTTPClient(),
        language: String = "auto",
        contextProvider: @escaping @Sendable () async -> TranscriptionContext? = {
            await DictationContextStore.shared.currentContext()
        }
    ) {
        self.baseURL = baseURL
        self.client = client
        self.language = language
        self.contextProvider = contextProvider
    }

    public func transcribe(audio: Data, filename: String) async throws -> String {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("transcribe"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "correct", value: "true"),
            URLQueryItem(name: "with_emotion", value: "false"),
            URLQueryItem(name: "lang", value: language)
        ]

        let boundary = "MiraNoteBoundary-\(UUID().uuidString)"
        var request = URLRequest(url: components.url!)
        // Explicit, because URLSession's implicit 60s already fails a
        // one-minute recording: the backend was measured at a worst case of
        // 84.3s, dominated by a roughly flat 60s correction call. Still below
        // Cloudflare's 125s edge timeout.
        request.timeoutInterval = 110
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipartBody(
            boundary: boundary,
            fieldName: "file",
            filename: filename,
            mimeType: "audio/m4a",
            fileData: audio,
            context: await contextProvider()
        )

        let data = try await client.send(request)
        do {
            let response = try JSONDecoder().decode(Response.self, from: data)
            return response.correctedText ?? response.rawText
        } catch {
            throw BackendError.decoding
        }
    }

    /// A `multipart/form-data` body with the audio file, plus an optional
    /// `context` text field carrying the per-user lexicon and corrections
    /// as JSON (miranote-api `poc/voice-to-text/README.md`, "Per-user
    /// context"); omitted entirely when there is nothing to send.
    static func multipartBody(
        boundary: String,
        fieldName: String,
        filename: String,
        mimeType: String,
        fileData: Data,
        context: TranscriptionContext? = nil
    ) -> Data {
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }
        if let contextJSON = context?.multipartFieldValue() {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"context\"\r\n\r\n")
            append(contextJSON)
            append("\r\n")
        }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(filename)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(fileData)
        append("\r\n--\(boundary)--\r\n")
        return body
    }

    /// The POC returns several fields; v1 only needs the text (spec D8 skips
    /// emotion and per-segment data).
    private struct Response: Decodable {
        let rawText: String
        let correctedText: String?

        enum CodingKeys: String, CodingKey {
            case rawText = "raw_text"
            case correctedText = "corrected_text"
        }
    }
}
