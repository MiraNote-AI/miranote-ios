import Foundation

/// Live `ChatService`: posts to the chatbot POC `/chat` endpoint and carries
/// the server-issued session id forward so the conversation stays multi-turn.
/// Backend contract (main.py): request {session_id?, message} ->
/// {session_id, reply, tool_trace}.
public struct LiveChatService: ChatService {
    /// Deliberately above `MiraCanvasCoordinator.defaultTurnTimeout`.
    /// Without an explicit value this inherits URLSession's 60s default,
    /// which ties the turn clock and surfaces one stall under two
    /// different failure messages.
    public static let requestTimeout: TimeInterval = 75

    private let baseURL: URL
    private let client: HTTPClient

    public init(
        baseURL: URL = MiraNoteConfig.Backend.chatBaseURL,
        client: HTTPClient = HTTPClient()
    ) {
        self.baseURL = baseURL
        self.client = client
    }

    private struct Request: Encodable {
        let sessionID: String?
        let message: String
        // Always present: the app's conversations are journal mode.
        let notes: [ChatNote]
        // Present only on canvas turns; the backend reads it as the
        // signal to release its page-edit tools.
        let page: PageBody?

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id"
            case message
            case notes
            case page
        }
    }

    /// What a canvas turn says this app lands (`page.can`, ios #166): with
    /// `add_text` the server offers Mira her write tool instead of the
    /// `create_note` fallback older builds land through `landedDraft`.
    static let canvasCapabilities = ["add_text"]

    /// The map plus the base64 JPEG, in the shape the backend's PageIn
    /// expects.
    private struct PageBody: Encodable {
        let width: Double
        let height: Double
        let background: String
        let palette: [String]
        let elements: [PageMap.Element]
        let omitted: Int
        let image: String?
        let can: [String]

        init(_ context: PageContext) {
            width = context.map.width
            height = context.map.height
            background = context.map.background
            palette = context.map.palette
            elements = context.map.elements
            omitted = context.map.omitted
            image = context.image?.base64EncodedString()
            can = LiveChatService.canvasCapabilities
        }
    }

    private struct Response: Decodable {
        let sessionID: String
        let reply: String
        let toolTrace: [TraceEntry]?

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id"
            case reply
            case toolTrace = "tool_trace"
        }
    }

    /// One tool call the backend made during the turn. Every tool has its
    /// own args shape, so decoding is lenient: only the fields of the calls
    /// the app acts on matter.
    private struct TraceEntry: Decodable {
        let name: String
        let args: Args?

        struct Args: Decodable {
            let title: String?
            let body: String?
            let prompt: String?
            let changes: [ElementChange]?
            let id: String?
            let instruction: String?
            // add_text
            let text: String?
            let role: String?
            let below: String?
        }

        enum CodingKeys: String, CodingKey {
            case name
            case args
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            args = try? container.decodeIfPresent(Args.self, forKey: .args)
        }
    }

    public func reply(
        to message: String, sessionID: String?,
        notes: [ChatNote], page: PageContext?
    ) async throws -> ChatReply {
        let url = baseURL.appendingPathComponent("chat")
        let response: Response = try await client.postJSON(
            to: url,
            body: Request(
                sessionID: sessionID, message: message, notes: notes,
                page: page.map(PageBody.init)
            ),
            timeout: Self.requestTimeout
        )
        // A blank bubble is worse than a failure card: treat it as one.
        guard !response.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackendError.decoding
        }
        let trace = response.toolTrace ?? []
        let draft = trace
            .first { $0.name == "create_note" }
            .flatMap { entry -> ChatPageDraft? in
                guard let title = entry.args?.title else { return nil }
                return ChatPageDraft(title: title, body: entry.args?.body ?? "")
            }
        // Several edit_page calls in one turn merge into one change, so
        // the user gets one receipt and one undo step.
        let edits = PageEditGuard.merge(
            trace.filter { $0.name == "edit_page" }.compactMap { $0.args?.changes }
        )
        let background = trace.compactMap { entry -> BackgroundRequest? in
            switch entry.name {
            case "set_background":
                guard let prompt = entry.args?.prompt, !prompt.isEmpty else { return nil }
                return .set(prompt: prompt)
            case "clear_background":
                return .clear
            default:
                return nil
            }
        }.last
        let restyle = trace
            .first { $0.name == "restyle_photo" }
            .flatMap { entry -> PhotoRestyleRequest? in
                guard let handle = entry.args?.id,
                      let instruction = entry.args?.instruction,
                      !handle.isEmpty, !instruction.isEmpty else { return nil }
                return PhotoRestyleRequest(handle: handle, instruction: instruction)
            }
        return ChatReply(
            text: response.reply, sessionID: response.sessionID, pageDraft: draft,
            pageEdits: edits, backgroundRequest: background, photoRestyle: restyle,
            textAdditions: Self.textAdditions(in: trace)
        )
    }

    /// Every add_text call, in order. Blank words are no words; an unknown
    /// role is plain text, and a blank `below` names no element.
    private static func textAdditions(in trace: [TraceEntry]) -> [TextAddition] {
        trace.filter { $0.name == "add_text" }.compactMap { entry in
            guard let words = entry.args?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !words.isEmpty else { return nil }
            let below = entry.args?.below?.trimmingCharacters(in: .whitespaces)
            return TextAddition(
                text: words,
                role: entry.args?.role.flatMap(TextAddition.Role.init(rawValue:)) ?? .text,
                below: below?.isEmpty == false ? below : nil
            )
        }
    }
}

extension BackendError {
    /// The chat server's 404 for a session it no longer holds (idle TTL or
    /// a restart, #281): the turn goes out again, once, in a new session.
    /// Any other 404 (a wrong route, the tunnel's page) is not this.
    var isUnknownSession: Bool {
        guard case .server(status: 404, let detail) = self,
              let data = detail?.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["detail"] as? String == "unknown session_id"
    }
}
