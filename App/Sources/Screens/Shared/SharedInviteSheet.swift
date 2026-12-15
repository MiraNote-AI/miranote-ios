import MiraNoteKit
import SwiftUI
import UIKit

/// Invite (design.md 1.1 step 4, 3; Q5, Q14): "Can add pages" and "Can
/// view", each with Share (the system share sheet with the URL) and Copy,
/// and the day the links stop working. The owner also resets them, after a
/// confirm. Editors share only; viewers have no Invite at all. The links
/// come from the server, so the sheet needs the network and says so
/// offline instead of spinning.
struct SharedInviteSheet: View {
    let collectionID: UUID

    @State private var links: [SharedRole: SharedLink] = [:]
    @State private var problem: SharingProblem?
    @State private var loading = false
    @State private var confirmsReset = false
    @State private var copied: SharedRole?

    private var engine: SharingEngine? { SharedCollections.engine }
    private var collection: SharedCollection? { engine?.library.collection(collectionID) }
    private static let roles: [SharedRole] = [.editor, .viewer]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Invite to \(collection?.title ?? "")")
                .font(.miraPageTitle)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shared.invite.title")
            if let problem {
                problemView(problem)
            } else {
                ForEach(Self.roles, id: \.self) { row($0) }
                if let day = SharedLinkText.until(Array(links.values), locale: AppSettings.shared.language.locale) {
                    Text("Anyone with this link can see the pages in this collection until \(day).")
                        .font(Sans.font(size: 13, weight: 500))
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("shared.invite.expiry")
                }
                if collection?.role == .owner { resetButton }
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
        .presentationDetents([.medium, .large])
        // A system sheet: light whatever the theme, as the journal's.
        .preferredColorScheme(.light)
        // Again when the phone comes back online.
        .task(id: SharedCollections.online) { await load(reset: false) }
    }

    /// "Can add pages" or "Can view": the link, then Share and Copy.
    private func row(_ role: SharedRole) -> some View {
        let link = links[role]
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if role == .editor { Text("Can add pages") } else { Text("Can view") }
                }
                .font(Sans.font(size: 16, weight: 600))
                .foregroundStyle(Palette.ink)
                Group {
                    if let link {
                        Text(verbatim: Self.shortForm(link.url))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .font(.miraCaption)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("shared.invite.\(role.rawValue).link")
            }
            Spacer(minLength: 0)
            if let link {
                ShareLink(item: link.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(SoftPill())
                .accessibilityIdentifier("shared.invite.\(role.rawValue).share")
                Button { copy(link, role) } label: {
                    if copied == role {
                        Label("Copied", systemImage: "checkmark")
                    } else {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                }
                .buttonStyle(SoftPill())
                .accessibilityIdentifier("shared.invite.\(role.rawValue).copy")
            }
        }
        .labelStyle(.iconOnly)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF6F4EF)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color(hex: 0xD8D5C9), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared.invite.\(role.rawValue)")
    }

    private var resetButton: some View {
        Button { confirmsReset = true } label: {
            Label("Reset links", systemImage: "arrow.counterclockwise")
                .font(Sans.font(size: 15, weight: 600))
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(loading || links.count < Self.roles.count)
        .accessibilityIdentifier("shared.invite.reset")
        // On the button, so its popover points at it.
        .confirmationDialog("Reset both links?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset links", role: .destructive) { Task { await load(reset: true) } }
                .accessibilityIdentifier("shared.invite.reset.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The links you sent stop working. People already in the collection stay.")
        }
    }

    private func problemView(_ problem: SharingProblem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(SharedProblemText.text(problem))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shared.invite.problem")
            } icon: {
                Image(systemName: problem == .offline ? "wifi.slash" : "exclamationmark.circle")
            }
            .font(Sans.font(size: 15, weight: 600))
            .foregroundStyle(Palette.ink)
            // Suspended, trying again cannot work (api #178).
            if problem != .suspended {
                Button("Try again") { Task { await load(reset: false) } }
                    .buttonStyle(SoftPill())
                    .disabled(loading)
                    .accessibilityIdentifier("shared.invite.retry")
            }
        }
    }

    /// Both links, asked for together. Offline, nothing is asked: the
    /// sheet says so at once.
    private func load(reset: Bool) async {
        guard let engine, !loading else { return }
        guard SharedCollections.online else {
            problem = .offline
            return
        }
        loading = true
        problem = nil
        if reset { links = [:] }
        do {
            async let editor = engine.inviteLink(for: collectionID, role: .editor, reset: reset)
            async let viewer = engine.inviteLink(for: collectionID, role: .viewer, reset: reset)
            let answered = try await [editor, viewer]
            links = Dictionary(uniqueKeysWithValues: answered.map { ($0.role, $0) })
        } catch {
            problem = SharingProblem(error)
        }
        loading = false
    }

    private func copy(_ link: SharedLink, _ role: SharedRole) {
        UIPasteboard.general.url = link.url
        withAnimation { copied = role }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == role { withAnimation { copied = nil } }
        }
    }

    /// "share.miranote.app/s/Xb3k...": the host and path, no scheme.
    static func shortForm(_ url: URL) -> String {
        (url.host() ?? "") + url.path()
    }
}

/// A sharing problem in plain words.
enum SharedProblemText {
    static func text(_ problem: SharingProblem) -> String {
        switch problem {
        case .offline, .rateLimited, .signedOut, .failed: return attempt(problem)
        case .collectionLimit: return String(appCopy: "You can make up to 50 shared collections.")
        case .invalidName: return String(appCopy: "Use 1 to 40 characters.")
        case .invalidTitle: return String(appCopy: "Use 1 to 80 characters.")
        case .notAllowed: return String(appCopy: "Only the owner can do that.")
        case .gone: return String(appCopy: "You're no longer in this collection.")
        case .notAnEditor: return String(appCopy: "Only an editor can become the owner.")
        case .ownerMustTransfer: return String(appCopy: "Choose a new owner before you leave.")
        case .suspended: return String(appCopy: "Your sharing is suspended.")
        }
    }

    /// The problems of the try itself rather than of the request.
    private static func attempt(_ problem: SharingProblem) -> String {
        switch problem {
        case .offline: return String(appCopy: "You're offline. Invite links need a connection.")
        case .rateLimited: return String(appCopy: "Too many tries. Try again in a little while.")
        case .signedOut: return String(appCopy: "Sign in again in Settings to share.")
        default: return String(appCopy: "Something went wrong. Try again.")
        }
    }
}
