import Foundation

// MARK: - Errors

/// A `reason` code from a refusal (`{"reason", "detail"}`, design.md 6.2).
public enum SharingReason: Equatable, Sendable {
    case invalidName, invalidTitle, collectionLimit, ownerMustTransfer, notFound
    case linkExpired, linkRevoked, collectionDeleted, collectionFull, cannotJoin, profileRequired
    case versionConflict(currentVersion: Int)
    case forbiddenRole, invalidDoc, assetMissing, authorMismatch, docTooLarge, pageLimit
    case tooLarge, unsupportedType, quotaExceeded(used: Int64, limit: Int64), notMember, notAnEditor
    /// The account's sharing writes and joins are refused (api #178).
    case suspended
    /// A report's reason or note the server does not take (api #187).
    case invalidReason, invalidNote
    /// A code this build does not know, or none ("").
    case other(String)

    private static let plain: [String: SharingReason] = [
        "invalid_name": .invalidName, "invalid_title": .invalidTitle, "collection_limit": .collectionLimit,
        "owner_must_transfer": .ownerMustTransfer, "not_found": .notFound, "link_expired": .linkExpired,
        "link_revoked": .linkRevoked, "collection_deleted": .collectionDeleted,
        "collection_full": .collectionFull, "cannot_join": .cannotJoin, "profile_required": .profileRequired,
        "forbidden_role": .forbiddenRole, "invalid_doc": .invalidDoc, "asset_missing": .assetMissing,
        "author_mismatch": .authorMismatch, "doc_too_large": .docTooLarge, "page_limit": .pageLimit,
        "too_large": .tooLarge, "unsupported_type": .unsupportedType, "not_member": .notMember,
        "not_an_editor": .notAnEditor, "suspended": .suspended, "invalid_reason": .invalidReason,
        "invalid_note": .invalidNote
    ]

    /// Reads a refusal's body. Extra fields sit beside `reason`:
    /// `current_version` on a version conflict, `used` and `limit` on a full quota.
    init(status: Int, body: [String: Any]) {
        let code = body["reason"] as? String ?? ""
        switch code {
        case "version_conflict":
            self = .versionConflict(currentVersion: (body["current_version"] as? NSNumber)?.intValue ?? 0)
        case "quota_exceeded":
            self = .quotaExceeded(used: (body["used"] as? NSNumber)?.int64Value ?? 0,
                                  limit: (body["limit"] as? NSNumber)?.int64Value ?? 0)
        case "" where status == 404:
            self = .notFound
        default:
            self = Self.plain[code] ?? .other(code)
        }
    }

    /// The wire code, kept on a stopped outbox item.
    public var code: String {
        switch self {
        case .versionConflict: return "version_conflict"
        case .quotaExceeded: return "quota_exceeded"
        case .other(let code): return code
        default: return Self.plain.first { $0.value == self }?.key ?? ""
        }
    }
}

public enum SharingError: Error, Equatable {
    /// No answer: offline, unreachable, timed out, or the answer was lost.
    case network(BackendError)
    /// The server failed (5xx), or storage refused a presigned transfer.
    case unavailable(status: Int)
    /// A 429 other than a full quota (`reason: "rate_limited"`): try again
    /// after the server's `Retry-After` seconds when it gave them.
    case rateLimited(retryAfter: TimeInterval?)
    /// Refused for good (other 4xx): retrying the same request will not help.
    case refused(status: Int, reason: SharingReason, detail: String?)
    /// No sign-in, or the server no longer takes it.
    case signedOut
    case decoding

    /// The outbox tries again later (design.md 5.2).
    public var isRetryable: Bool {
        switch self {
        case .network, .unavailable, .rateLimited: return true
        case .refused, .signedOut, .decoding: return false
        }
    }

    /// Any failure from `HTTPClient`, read the sharing way.
    public init(_ error: Error) {
        switch error {
        case let sharing as SharingError: self = sharing
        case AccountError.signedOut: self = .signedOut
        case BackendError.server(let status, let detail): self = Self.answer(status: status, detail: detail)
        case BackendError.decoding: self = .decoding
        case BackendError.limitReached: self = .unavailable(status: 429)
        case let backend as BackendError: self = .network(backend)
        default: self = .network(.unreachable)
        }
    }

    static func answer(status: Int, detail: String?, retryAfter: TimeInterval? = nil) -> SharingError {
        let body = detail?.data(using: .utf8)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let reason = SharingReason(status: status, body: body)
        switch status {
        case 401: return .signedOut
        case 500...: return .unavailable(status: status)
        case 429 where reason.code != "quota_exceeded": return .rateLimited(retryAfter: retryAfter)
        default: return .refused(status: status, reason: reason, detail: body["detail"] as? String)
        }
    }
}

// MARK: - JSON

/// The wire's dates are ISO 8601 (with or without fractions, as Python's
/// `isoformat()` writes them), and a page document leaves out the page's
/// local-only fields (design.md 4.2).
enum SharingJSON {
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.userInfo[.sharedPageDoc] = true
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var box = encoder.singleValueContainer()
            try box.encode(formatter(fractions: true).string(from: date))
        }
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let box = try decoder.singleValueContainer()
            let text = try box.decode(String.self)
            guard let date = formatter(fractions: false).date(from: text)
                    ?? formatter(fractions: true).date(from: text) else {
                throw DecodingError.dataCorruptedError(in: box, debugDescription: "not ISO 8601: \(text)")
            }
            return date
        }
        return decoder
    }

    private static func formatter(fractions: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        if fractions { formatter.formatOptions.insert(.withFractionalSeconds) }
        return formatter
    }
}

extension CodingUserInfoKey {
    /// Set: `Memory` encodes as a shared page document, without `savedAt`,
    /// `isDraft` and `hasBeenSaved` (only saved pages are shared).
    static let sharedPageDoc = CodingUserInfoKey(rawValue: "miranote.sharedPageDoc")!
}
