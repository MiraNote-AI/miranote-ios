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
    /// Whether the per-user context goes with each request:
    /// `MiraNoteConfig.Dictation.uploadsContext`, off unless the build turns
    /// it on. Off, the request is the audio alone, as before the context
    /// existed: the stores are not read for it and `history` is dropped.
    private let uploadsContext: Bool
    /// A cached read of the on-device lexicon and corrections (the
    /// per-user context); defaults to the real on-device store.
    private let contextProvider: @Sendable () async -> TranscriptionContext?
    /// Picks the text to insert from the raw and clean transcripts (the
    /// learned style preference); defaults to the real on-device store.
    private let textChooser: @Sendable (_ raw: String, _ clean: String?) async -> String

    public init(
        baseURL: URL = MiraNoteConfig.Backend.voiceBaseURL,
        client: HTTPClient = HTTPClient(),
        language: String = "auto",
        uploadsContext: Bool = MiraNoteConfig.Dictation.uploadsContext,
        contextProvider: @escaping @Sendable () async -> TranscriptionContext? = {
            await DictationContextStore.shared.currentContext()
        },
        textChooser: @escaping @Sendable (_ raw: String, _ clean: String?) async -> String = {
            await DictationContextStore.shared.chooseText(raw: $0, clean: $1)
        }
    ) {
        self.baseURL = baseURL
        self.client = client
        self.language = language
        self.uploadsContext = uploadsContext
        self.contextProvider = contextProvider
        self.textChooser = textChooser
    }

    public func transcribe(audio: Data, filename: String) async throws -> String {
        try await transcribe(audio: audio, filename: filename, history: nil)
    }

    public func transcribe(audio: Data, filename: String, history: String?) async throws -> String {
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
            context: uploadsContext ? TranscriptionContext.adding(history: history, to: await contextProvider()) : nil
        )

        let data = try await client.send(request)
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw BackendError.decoding
        }
        return await textChooser(response.correctedText ?? response.rawText, response.cleanText)
    }

    /// A `multipart/form-data` body with the audio file, plus an optional
    /// `context` text field carrying the per-user lexicon, corrections and
    /// history as JSON (miranote-api `poc/voice-to-text/README.md`, "Per-user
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
    /// emotion and per-segment data). `clean_text` is the self-hosted
    /// engine's filler-free version, absent on every other engine.
    private struct Response: Decodable {
        let rawText: String
        let correctedText: String?
        let cleanText: String?

        enum CodingKeys: String, CodingKey {
            case rawText = "raw_text"
            case correctedText = "corrected_text"
            case cleanText = "clean_text"
        }
    }
}
