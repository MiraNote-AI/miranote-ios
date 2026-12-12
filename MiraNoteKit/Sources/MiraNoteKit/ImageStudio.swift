import Foundation
import StickerEdgeCore

/// What the image-generation POC can produce from a prompt.
public enum GeneratedImageKind: String, Sendable {
    /// Transparent-background subject art (the POC removes the background).
    case sticker
    /// Full-bleed page backdrop art (the api's background command).
    case background
    /// Standalone subject illustration (the api's art command).
    case art
}

/// Generated stickers, and which of them still have their background.
///
/// Cutting a sticker out can fail on its own merits -- a generated image with
/// no salient subject gives Vision nothing to lift -- and that is not a reason
/// to throw the picture away. Callers show every image and mention the ones
/// that came back whole.
public struct StickerGeneration: Sendable, Equatable {
    public let images: [Data]
    /// Positions in `images` whose background could not be removed.
    public let unmatted: [Int]

    public init(images: [Data], unmatted: [Int] = []) {
        self.images = images
        self.unmatted = unmatted
    }

    public var allMatted: Bool { unmatted.isEmpty }
}

/// The image pipelines behind the Image panel and photo editing. Backend
/// mapping: image-generation POC (/generate, /cutout, /stylize, /border).
public protocol ImageStudioService: Sendable {
    /// Text-to-image; returns one or more encoded images.
    func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data]
    /// Background removal; `target` optionally names the subject to keep.
    func cutout(image: Data, target: String?) async throws -> Data
    /// Instruction-guided image-to-image edit.
    func stylize(image: Data, instruction: String) async throws -> Data
    /// The white sticker outline around a cutout.
    func outline(image: Data) async throws -> Data
    /// Get ready for a cut-out soon (the Sticker panel just opened): loads
    /// what the first one would otherwise wait for.
    func prepare()
    /// One warm sentence about the photo (vision) -- page context for chat.
    func describe(image: Data) async throws -> String
    /// Stickers plus per-image matte results, for callers that offer a choice.
    func generateStickers(prompt: String) async throws -> StickerGeneration
    /// Asks the writer's OK to send content before the work starts (#151),
    /// then for sign-in (#95): the consent wrapper (`ServiceContainer.asking`)
    /// shows the sheets when needed and throws `AIConsentError` for a Not
    /// now; any other service says yes.
    func askToSend() async throws
}

public extension ImageStudioService {
    func prepare() {}

    func askToSend() async throws {}

    /// Default for any service that mattes server-side: what comes back is
    /// already cut out, or the call threw.
    func generateStickers(prompt: String) async throws -> StickerGeneration {
        StickerGeneration(images: try await generate(kind: .sticker, prompt: prompt))
    }
}

/// Why an Outline could not be drawn, in words the user can act on.
public enum OutlineError: Error, LocalizedError {
    /// The image has no opaque px at all: trying again will not help.
    case nothingVisible

    public var errorDescription: String? {
        switch self {
        case .nothingVisible:
            return String(appCopy: "This sticker has nothing visible to outline.")
        }
    }
}

/// Deterministic offline double: instant tiny PNGs, no network.
public struct MockImageStudioService: ImageStudioService {
    /// A valid 8x8 opaque tan PNG -- visible in snapshots, and opaque so
    /// the accessibility tree never prunes a fully transparent element.
    public static let tinyPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGM4uWkqVsQwtCQAoMWEAbpmkkwAAAAASUVORK5CYII="
    )!

    public init() {}

    public func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data] {
        try await Task.sleep(for: .milliseconds(200))
        return [Self.tinyPNG, Self.tinyPNG]
    }

    public func cutout(image: Data, target: String?) async throws -> Data {
        try await Task.sleep(for: .milliseconds(200))
        return Self.tinyPNG
    }

    public func stylize(image: Data, instruction: String) async throws -> Data {
        try await Task.sleep(for: .milliseconds(200))
        return Self.tinyPNG
    }

    public func outline(image: Data) async throws -> Data {
        try await Task.sleep(for: .milliseconds(200))
        return Self.tinyPNG
    }

    public func describe(image: Data) async throws -> String {
        try await Task.sleep(for: .milliseconds(80))
        return "a warm little photo"
    }
}

/// A failed /stylize, by the reason the server names: it answers each
/// failure with `{"status": "error", "reason": ..., "message": ...}`
/// (miranote-api #96). Each known reason reads as the app's own copy, in
/// the chosen language; the server's English `message` shows only for a
/// reason this build does not know yet.
public struct ImageEditError: LocalizedError, Equatable {
    public let status: Int
    public let reason: String
    public let message: String

    public var errorDescription: String? {
        switch reason {
        case "unreadable_image":
            return String(appCopy: "Mira couldn't read that picture. Try a different one.")
        case "image_too_large":
            return String(appCopy: "That picture is too large to edit. Try a smaller one.")
        case "bad_request":
            return String(appCopy: "Mira couldn't make sense of that edit. Try different words.")
        case "edit_refused":
            return String(appCopy: "Mira won't make that edit. Try describing it differently.")
        case "no_image", "provider_error":
            return String(appCopy: "Mira couldn't make the edit. Try again.")
        case "busy":
            return String(appCopy: "Mira is busy right now. Wait a moment and try again.")
        case "edit_timeout":
            return BackendError.timedOut.errorDescription
        default:
            return message.isEmpty ? BackendError.server(status: status, detail: nil).errorDescription : message
        }
    }

    /// A 504 by its status: Cloudflare puts its own page in place of the
    /// body (as for a 502), so it reads as the timeout it is. Otherwise
    /// the body's reason when it has one, else the status alone, as
    /// before (an older server).
    static func from(status: Int, detail: String?) -> Error {
        struct Body: Decodable {
            let status: String
            let reason: String
            // Shown only for a reason the app does not know, so a body
            // without one still reads as the app's copy.
            let message: String?
        }
        if status == 504 { return BackendError.timedOut }
        if let data = detail?.data(using: .utf8),
           let body = try? JSONDecoder().decode(Body.self, from: data),
           body.status == "error", !body.reason.isEmpty {
            return ImageEditError(status: status, reason: body.reason, message: body.message ?? "")
        }
        return BackendError.server(status: status, detail: detail)
    }
}

/// A /generate the image service gave up on (504): the picture ran past the
/// server's own time budget for one generation. Said here rather than in
/// BackendError's status table, which every endpoint shares.
public struct GenerationTimeoutError: LocalizedError, Equatable {
    public var errorDescription: String? {
        String(appCopy: """
            That picture took too long to make. Try again; \
            if it keeps happening, tell the team.
            """)
    }
}

/// Live client for the image-generation POC.
///
/// Given a `matte`, the two pipelines that are pure background removal stop
/// going to the server at all: a cutout with no target, and the sticker pass
/// after `/generate` has drawn the image. Both are Apple Vision either way --
/// this only decides whose silicon runs it. Doing it here keeps every caller
/// and the whole `ImageStudioService` surface unchanged.
///
/// It also takes both off the tunnel, where they were the two calls closest to
/// Cloudflare's 125s ceiling, and leaves them working with the backend down.
///
/// A cutout *with* a target stays remote: Vision is about 3% of that pipeline
/// and GroundingDINO and SAM, which are the rest of it, are far too large to
/// ship in an app.
public struct LiveImageStudioService: ImageStudioService {
    private let baseURL: URL
    private let client: HTTPClient
    private let matte: ForegroundMatte?
    private let localOutline: Bool

    /// `localOutline` draws the Outline tool's white edge on this phone
    /// (StickerEdge) instead of posting the sticker to /border: that round
    /// trip carried 0.3-0.9 MB each way and took longer than the cut-out.
    public init(
        baseURL: URL = MiraNoteConfig.Backend.imageBaseURL,
        client: HTTPClient = HTTPClient(),
        matte: ForegroundMatte? = nil,
        localOutline: Bool = false
    ) {
        self.baseURL = baseURL
        self.client = client
        self.matte = matte
        self.localOutline = localOutline
    }

    /// A cutout with no target runs on this phone (Vision), not the server.
    public var cutsLocally: Bool { matte != nil }

    /// The Outline tool's edge is drawn on this phone, not the server.
    public var outlinesLocally: Bool { localOutline }

    public func prepare() {
        matte?.warmUp()
    }

    public func generate(kind: GeneratedImageKind, prompt: String) async throws -> [Data] {
        guard kind == .sticker, matte != nil else {
            return try await remoteGenerate(kind: kind, prompt: prompt, matte: nil)
        }
        // Drop the per-image matte results: a caller on this path asked for
        // pictures, not a report. generateStickers is where they survive.
        return try await generateStickers(prompt: prompt).images
    }

    public func generateStickers(prompt: String) async throws -> StickerGeneration {
        guard let matte else {
            return StickerGeneration(images: try await remoteGenerate(
                kind: .sticker, prompt: prompt, matte: nil))
        }
        let raw = try await remoteGenerate(kind: .sticker, prompt: prompt, matte: "none")

        var images: [Data] = []
        var unmatted: [Int] = []
        for (index, image) in raw.enumerated() {
            // The lift and the cut run detached, so they would not see a
            // cancelled generation: stop here rather than pay ~0.5 s an image
            // for pictures nobody is waiting for.
            try Task.checkCancellation()
            do {
                let lifted = try await Self.lift(image, with: matte)
                images.append(await Self.withoutModelEdge(raw: image, lifted: lifted))
            } catch {
                // The picture is already here and already paid for. Keep it,
                // background and all, and let the caller say so.
                images.append(image)
                unmatted.append(index)
            }
        }
        return StickerGeneration(images: images, unmatted: unmatted)
    }

    /// `matte` is the server's background remover: "none" tells it to skip the
    /// step because this device does it. The field is ignored by any build of
    /// the service that predates it, which would then matte server-side and
    /// leave the local pass with an already-transparent image to fail on -- so
    /// this needs the api-side change deployed first.
    private func remoteGenerate(
        kind: GeneratedImageKind, prompt: String, matte: String?
    ) async throws -> [Data] {
        struct Request: Encodable {
            let command: String
            let prompt: String
            let expand: Bool
            let matte: String?
        }
        struct Response: Decodable {
            let images: [String]
        }
        // Generation legitimately runs past URLSession's 60s default (two
        // images plus background removal), but it must still finish inside
        // Cloudflare's 125s proxy read timeout, which cannot be raised below
        // the Enterprise plan. Measured worst case on the host Mac is 36.8s
        // for a cutout, so 110s is a ceiling rather than the normal path.
        let response: Response
        do {
            response = try await client.postJSON(
                to: baseURL.appendingPathComponent("generate"),
                body: Request(command: kind.rawValue, prompt: prompt,
                              expand: true, matte: matte),
                timeout: 110
            )
        } catch BackendError.server(status: 504, _) {
            throw GenerationTimeoutError()
        }
        let decoded = response.images.compactMap { Data(base64Encoded: $0) }
        guard !decoded.isEmpty else { throw BackendError.decoding }
        return decoded
    }

    public func cutout(image: Data, target: String?) async throws -> Data {
        var query: [URLQueryItem] = []
        if let target, !target.isEmpty {
            query.append(URLQueryItem(name: "prompt", value: target))
        } else if let matte {
            return try await Self.lift(image, with: matte)
        }
        do {
            return try await uploadForImage(path: "cutout", image: image, query: query)
        } catch BackendError.server(let status, let detail) {
            throw CutoutError.from(status: status, detail: detail, named: !query.isEmpty)
        }
    }

    /// Vision off the calling executor: `perform` is synchronous and takes
    /// long enough to be worth not doing on whatever thread asked.
    private static func lift(_ image: Data, with matte: ForegroundMatte) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            try matte.removeBackground(image)
        }.value
    }

    /// A generated sticker without the white die-cut edge the model drew round
    /// it (see StickerEdge): stickers come out bare, and Outline adds an edge on
    /// request. If StickerEdge cannot read the images, Vision's cut is kept as
    /// it was, model edge and all.
    private static func withoutModelEdge(raw: Data, lifted: Data) async -> Data {
        await Task.detached(priority: .userInitiated) {
            (try? StickerEdge.cleanCut(raw: raw, lifted: lifted)) ?? lifted
        }.value
    }

    public func stylize(image: Data, instruction: String) async throws -> Data {
        do {
            return try await uploadForImage(
                path: "stylize",
                image: image,
                query: [URLQueryItem(name: "prompt", value: instruction)]
            )
        } catch BackendError.server(let status, let detail) {
            throw ImageEditError.from(status: status, detail: detail)
        }
    }

    public func outline(image: Data) async throws -> Data {
        if localOutline {
            return try await Task.detached(priority: .userInitiated) {
                do {
                    return try StickerEdge.outline(lifted: image)
                } catch StickerEdge.Failure.nothingLifted {
                    throw OutlineError.nothingVisible
                }
            }.value
        }
        return try await uploadForImage(
            path: "border",
            image: image,
            query: [URLQueryItem(name: "mode", value: "outline")]
        )
    }

    public func describe(image: Data) async throws -> String {
        struct Response: Decodable {
            let description: String
        }
        let data = try await upload(path: "describe", image: image, query: [])
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              !response.description.isEmpty else {
            throw BackendError.decoding
        }
        return response.description
    }

    /// POST one image file (multipart) with query params; decode `{image}`.
    private func uploadForImage(path: String, image: Data, query: [URLQueryItem]) async throws -> Data {
        struct Response: Decodable {
            let image: String
        }
        let data = try await upload(path: path, image: image, query: query)
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              let decoded = Data(base64Encoded: response.image) else {
            throw BackendError.decoding
        }
        return decoded
    }

    /// POST one image file (multipart); return the raw response body.
    private func upload(path: String, image: Data, query: [URLQueryItem]) async throws -> Data {
        var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )!
        if !query.isEmpty {
            // Keep Foundation's escaping (it correctly encodes separators
            // like & and = inside values), then fix its one gap: a bare '+'
            // that the server would decode as a space.
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        let boundary = "MiraNoteBoundary-\(UUID().uuidString)"
        var request = URLRequest(url: components.url!)
        // Same ceiling as /generate: below Cloudflare's 125s edge timeout.
        request.timeoutInterval = 110
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = LiveVoiceTranscriptionService.multipartBody(
            boundary: boundary,
            fieldName: "file",
            filename: "image.png",
            mimeType: "image/png",
            fileData: image
        )
        return try await client.send(request)
    }
}
