import Foundation

// What the first share, the Invite sheet and Rename need besides the
// engine (ios #317, design.md 1.1 and 3): the server's rules for names and
// titles, what went wrong in the writer's terms, and the day a link ends.

/// Names and titles as the server takes them (api #174): trimmed, 1-40
/// (a display name) or 1-80 (a collection title) characters counted as
/// code points, with no control characters.
public enum SharedNaming {
    public static let nameLimit = 40
    public static let titleLimit = 80

    /// The name as it would be sent, or nil when the server would refuse
    /// it (`invalid_name`).
    public static func displayName(_ raw: String) -> String? {
        clean(raw, limit: nameLimit)
    }

    /// The title as it would be sent, or nil (`invalid_title`).
    public static func title(_ raw: String) -> String? {
        clean(raw, limit: titleLimit)
    }

    private static func clean(_ raw: String, limit: Int) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let scalars = trimmed.unicodeScalars
        guard (1...limit).contains(scalars.count),
              !scalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return trimmed
    }
}

/// What went wrong with a sharing call, as the writer is told it (the app
/// words each case).
public enum SharingProblem: Equatable, Sendable {
    /// No answer: the phone is offline or the server unreachable.
    case offline
    /// Too many tries (`rate_limited`).
    case rateLimited
    /// 50 collections of their own already (`collection_limit`).
    case collectionLimit
    case invalidName
    case invalidTitle
    /// The writer's role does not allow it (`forbidden_role`).
    case notAllowed
    /// No longer in the collection, or it is gone.
    case gone
    /// A new owner must be an editor (`not_an_editor`, ios #321).
    case notAnEditor
    /// The owner leaves only after handing over (`owner_must_transfer`).
    case ownerMustTransfer
    /// The sign-in ended: sign in again.
    case signedOut
    /// The account's sharing is suspended (`suspended`, api #178): every
    /// write and join is refused until the team lifts it.
    case suspended
    /// Anything else: the server failed or answered what this build
    /// cannot read.
    case failed

    public init(_ error: Error) {
        switch SharingError(error) {
        case .network: self = .offline
        case .rateLimited: self = .rateLimited
        case .refused(_, let reason, _): self = Self(reason)
        case .signedOut: self = .signedOut
        case .unavailable, .decoding: self = .failed
        }
    }

    /// A refusal kept on a stopped outbox operation.
    public init(_ failure: SharingFailure) {
        self.init(SharingReason(status: failure.status, body: ["reason": failure.reason]))
    }

    private init(_ reason: SharingReason) {
        switch reason {
        case .collectionLimit: self = .collectionLimit
        case .invalidName: self = .invalidName
        case .invalidTitle: self = .invalidTitle
        case .forbiddenRole: self = .notAllowed
        case .notMember, .notFound, .collectionDeleted: self = .gone
        case .notAnEditor: self = .notAnEditor
        case .ownerMustTransfer: self = .ownerMustTransfer
        case .suspended: self = .suspended
        default: self = .failed
        }
    }
}

/// The Invite sheet's line (design.md 1.1): "Anyone with this link can
/// see the pages in this collection until Dec 28."
public enum SharedLinkText {
    /// The last day every one of `links` works ("Dec 28"), in `locale`
    /// and `timeZone`; nil without links. Each role's link is made when
    /// first asked for, so two links can end on different days: the
    /// earlier one is the day both still work.
    public static func until(_ links: [SharedLink], locale: Locale, timeZone: TimeZone = .current) -> String? {
        guard let end = links.map(\.expiresAt).min() else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: end)
    }
}
