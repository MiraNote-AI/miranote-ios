import Foundation

/// Live `TextTransformService`: posts the user's text to the text-clean-expand
/// POC and returns the transformed string. Endpoint/field mapping per the
/// integration spec (T3 table): clean -> /clean -> `cleaned`,
/// expand -> /expand -> `expanded`, polish -> /polish -> `polished`,
/// shorten -> /shorten -> `shortened` (the POC's target defaults to 50%);
/// a rewrite as asked -> /rewrite {text, instruction} -> `rewritten`.
///
/// Selected words (#238) add `before` and `after`, the rest of the block,
/// on /clean and /rewrite; the answer replaces the selection. Expand with
/// words selected posts {text, before, after, until_insert} and gets
/// `added`, the characters inserted at the insert point. Without words
/// selected, every body is today's.
public struct LiveTextTransformService: TextTransformService {
    private let baseURL: URL
    private let client: HTTPClient

    public init(
        baseURL: URL = MiraNoteConfig.Backend.textBaseURL,
        client: HTTPClient = HTTPClient()
    ) {
        self.baseURL = baseURL
        self.client = client
    }

    /// `before` and `after` are encoded only when given.
    private struct Request: Encodable {
        let text: String
        var before: String?
        var after: String?
    }

    public func transform(_ text: String, mode: TextTransformMode, around: TextSurroundings?) async throws -> String {
        if around != nil, mode != .clean { throw SelectedWordsUnsupported(mode: mode) }
        let url = baseURL.appendingPathComponent(mode.endpointPath)
        let body = Request(text: text, before: around?.before, after: around?.after)
        let response: Response = try await client.postJSON(to: url, body: body)
        guard let value = response.value(for: mode) else {
            throw BackendError.decoding
        }
        if around != nil { return try Self.replacement(value) }
        return value
    }

    /// `before` and `after` are encoded only when given.
    private struct RewriteRequest: Encodable {
        let text: String
        let instruction: String
        var before: String?
        var after: String?
    }

    private struct RewriteResponse: Decodable { let rewritten: String }

    public func rewrite(_ text: String, instruction: String, around: TextSurroundings?) async throws -> String {
        let response: RewriteResponse = try await client.postJSON(
            to: baseURL.appendingPathComponent("rewrite"),
            body: RewriteRequest(text: text, instruction: instruction, before: around?.before, after: around?.after)
        )
        if around != nil { return try Self.replacement(response.rewritten) }
        return response.rewritten
    }

    /// Replacement words for a selection: never nothing, which would
    /// delete the writer's words (the service answers that with a 502).
    private static func replacement(_ words: String) throws -> String {
        guard !words.trimmedOfWhitespace.isEmpty else { throw BackendError.decoding }
        return words
    }

    private struct ExpandInsertRequest: Encodable {
        let text: String
        let before: String
        let after: String
        let untilInsert: String

        enum CodingKeys: String, CodingKey {
            case text, before, after
            case untilInsert = "until_insert"
        }
    }

    private struct ExpandInsertResponse: Decodable {
        let expanded: String
        let added: String?
    }

    /// The answer counts only if it is exactly the block as sent with
    /// `added` at the insert point, byte for byte, and `added` holds words:
    /// anything else (an old server that ignored the fields, a changed
    /// word) is a failure, and nothing is shown.
    public func expand(inserting insert: ExpandInsert) async throws -> String {
        let response: ExpandInsertResponse = try await client.postJSON(
            to: baseURL.appendingPathComponent("expand"),
            body: ExpandInsertRequest(
                text: insert.text, before: insert.before, after: insert.after, untilInsert: insert.untilInsert
            )
        )
        guard let added = response.added, !added.trimmedOfWhitespace.isEmpty,
              response.expanded.utf8.elementsEqual((insert.head + added + insert.tail).utf8) else {
            throw BackendError.decoding
        }
        return added
    }

    /// The POC names the result field after the endpoint, so one decodable
    /// with optional fields covers all three modes.
    private struct Response: Decodable {
        let cleaned: String?
        let expanded: String?
        let polished: String?
        let shortened: String?

        func value(for mode: TextTransformMode) -> String? {
            switch mode {
            case .clean: return cleaned
            case .expand: return expanded
            case .polish: return polished
            case .shorten: return shortened
            }
        }
    }
}

private extension TextTransformMode {
    var endpointPath: String {
        switch self {
        case .clean: return "clean"
        case .expand: return "expand"
        case .polish: return "polish"
        case .shorten: return "shorten"
        }
    }
}
