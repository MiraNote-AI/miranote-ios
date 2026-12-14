import Foundation
import Observation

/// Opening a share link (design.md 1.2-1.3, ios #318): the invite as the
/// server shows it (route 11), then the join (route 12). A member goes
/// straight in; a writer the server has no name for is asked "How should
/// others see you?" first (`profile_required`).
@MainActor
@Observable
public final class SharedJoin: Identifiable {
    public enum Step: Equatable, Sendable {
        /// Asking the server what the link shows.
        case loading
        /// The invite: Join (signed out, Sign in with Apple to join) or Not now.
        case invite
        /// "How should others see you?": the server has no name for this account.
        case name
        case joining
        /// In: open this collection.
        case joined(UUID)
        case problem(JoinProblem)
    }

    /// The token the link opened with. SEAM for IOS-8 (#322): a Report from
    /// the join sheet sends it as `link_token` (api #187), which lets
    /// someone who has not joined report the collection.
    public let token: String
    /// What the server shows before joining (route 11): title, owner, counts.
    public private(set) var info: SharedLinkInfo?
    /// The cover's bytes, fetched once from its 1 h URL. nil: no cover, or
    /// it failed (the placeholder shows).
    public private(set) var cover: Data?
    public private(set) var step: Step = .loading
    /// The server refused the name sent (`invalid_name`).
    public private(set) var nameRefused = false

    @ObservationIgnored private let engine: SharingEngine
    /// The name step's name, sent again by Try again.
    @ObservationIgnored private var sentName: String?

    public init(token: String, engine: SharingEngine) {
        self.token = token
        self.engine = engine
    }

    /// The invite. A link cut short asks nothing: it no longer works. A
    /// member goes straight in, also through an expired or reset link (the
    /// server lets a member in through any of their collection's links).
    public func load() async {
        step = .loading
        guard SharedLinkToken.isValid(token) else {
            step = .problem(.linkGone(owner: nil))
            return
        }
        do {
            let info = try await engine.linkPreview(token)
            self.info = info
            if info.member {
                await join(displayName: nil)
            } else {
                step = .invite
                await loadCover(info.collection.coverURL)
            }
        } catch {
            let failure = SharingError(error)
            if engine.accountID() != nil, case .refused(410, let reason, _) = failure,
               reason == .linkExpired || reason == .linkRevoked {
                await join(displayName: nil)
            } else {
                step = .problem(JoinProblem(failure, owner: nil))
            }
        }
    }

    /// Join. Signed out, `permit` shows the sign-in sheet first; its Not
    /// now leaves the invite as it was.
    public func join(permit: () async -> Bool) async {
        guard await permit() else { return }
        await join(displayName: nil)
    }

    /// The name step's Continue.
    public func join(name: String) async {
        await join(displayName: name)
    }

    /// Try again: whatever failed, again.
    public func retry() async {
        if info == nil {
            await load()
        } else {
            await join(displayName: sentName)
        }
    }

    private func join(displayName: String?) async {
        step = .joining
        nameRefused = false
        sentName = displayName
        do {
            step = .joined(try await engine.join(token: token, title: info?.collection.title,
                                                 displayName: displayName))
        } catch {
            switch SharingError(error) {
            case .refused(409, .profileRequired, _):
                step = .name
            case .refused(422, .invalidName, _):
                nameRefused = true
                step = .name
            case .signedOut:
                // The sign-in ended (or never was): the invite offers it again.
                step = info == nil ? .problem(.failed) : .invite
            case let failure:
                step = .problem(JoinProblem(failure, owner: info?.collection.ownerName))
            }
        }
    }

    private func loadCover(_ url: URL?) async {
        guard let url, cover == nil else { return }
        cover = await engine.linkCover(url)
    }
}

/// Why a link did not let the writer in (design.md 1.2), as they are told.
public enum JoinProblem: Equatable, Sendable {
    /// Expired, reset, or its collection deleted, or no such link: "This
    /// link no longer works. Ask Ann for a new one." `owner` is the
    /// owner's name, when the invite showed it.
    case linkGone(owner: String?)
    /// Removed from the collection, or blocked by its owner. No reason is given.
    case cannotJoin
    /// 10 members already.
    case full
    /// In 100 shared collections already.
    case tooMany
    /// The account's sharing is suspended (api #178).
    case suspended
    case rateLimited
    /// No answer: try again.
    case offline
    case failed

    public init(_ error: SharingError, owner: String?) {
        switch error {
        case .network: self = .offline
        case .rateLimited: self = .rateLimited
        case .refused(_, let reason, _):
            switch reason {
            case .notFound, .linkExpired, .linkRevoked, .collectionDeleted: self = .linkGone(owner: owner)
            case .cannotJoin, .notMember: self = .cannotJoin
            case .collectionFull: self = .full
            case .collectionLimit: self = .tooMany
            case .suspended: self = .suspended
            default: self = .failed
            }
        case .unavailable, .decoding, .signedOut: self = .failed
        }
    }

    /// Trying again may work.
    public var canRetry: Bool {
        switch self {
        case .offline, .rateLimited, .failed: return true
        default: return false
        }
    }
}

extension SharingEngine {
    /// What a share link shows before joining (route 11), signed out too.
    public func linkPreview(_ token: String) async throws -> SharedLinkInfo {
        guard SharedLinkToken.isValid(token) else {
            throw SharingError.refused(status: 404, reason: .notFound, detail: nil)
        }
        do {
            return try await api.linkInfo(token: token)
        } catch {
            throw SharingError(error)
        }
    }

    /// A link's cover from its presigned URL; nil when it fails.
    public func linkCover(_ url: URL) async -> Data? {
        try? await api.download(url)
    }

    /// Joins through a share link (route 12, design.md 1.3) and returns the
    /// collection: on Home at once (named `title` until the pull brings the
    /// rest), then pulled. A member already in gets the collection with no
    /// change. `displayName` answers `profile_required` and is kept as the
    /// name others see.
    @discardableResult
    public func join(token: String, title: String?, displayName raw: String? = nil) async throws -> UUID {
        guard SharedLinkToken.isValid(token) else {
            throw SharingError.refused(status: 404, reason: .notFound, detail: nil)
        }
        guard accountID() != nil else { throw SharingError.signedOut }
        let name = try raw.map { raw in
            guard let name = SharedNaming.displayName(raw) else {
                throw SharingError.refused(status: 422, reason: .invalidName, detail: nil)
            }
            return name
        }
        let started = generation
        let answer: JoinAnswer
        do {
            answer = try await api.join(token: token, displayName: name)
        } catch {
            throw SharingError(error)
        }
        // Signed out (wiped) meanwhile: nothing to show.
        guard generation == started else { throw SharingError.signedOut }
        update {
            if let name { $0.displayName = name }
            if !$0.collections.contains(where: { $0.id == answer.collectionID }) {
                $0.collections.append(SharedCollection(id: answer.collectionID, title: title ?? "", ownerID: "",
                                                       role: answer.role, members: []))
            }
        }
        await pull(.joined)
        return answer.collectionID
    }
}
