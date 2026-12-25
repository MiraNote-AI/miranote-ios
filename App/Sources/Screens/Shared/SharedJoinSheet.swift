import MiraNoteKit
import SwiftUI
import UIKit

/// The join sheet (design.md 1.2-1.3): the collection's cover, title, who
/// invited the writer to add pages or to view, and how many members and
/// pages it has; then Join (signed out: Sign in with Apple to join, then
/// "How should others see you?" if the server has no name) or Not now.
/// A member never sees it: the collection opens. Why a link did not work
/// is said in design 1.2's words. Report (design.md 11, ios #322) sends the
/// link's token alone (api #188); it needs a sign-in, as Join does.
struct SharedJoinSheet: View {
    let join: SharedJoin
    var onJoined: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = LocalProfile.savedName(in: AppSettings.storeDefaults)
    @FocusState private var focused: Bool
    /// Half height for a problem, which is a line and a button or two.
    @State private var detent = PresentationDetent.large
    @State private var reporting: SharedReportSubject?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch join.step {
            case .problem(let problem):
                problemView(problem)
            case .name:
                nameStep
            case .loading, .invite, .joining, .joined:
                if let info = join.info {
                    invite(info)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                        .accessibilityIdentifier("shared.join.loading")
                    notNow
                }
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
        .presentationDetents([.medium, .large], selection: $detent)
        // A system sheet: light whatever the theme, as the journal's.
        .preferredColorScheme(.light)
        // Once: not again when the sign-in sheet over it goes.
        .task { if join.step == .loading, join.info == nil { await join.load() } }
        .onChange(of: join.step) { _, step in
            switch step {
            case .problem: detent = .medium
            case .joined(let id):
                onJoined(id)
                dismiss()
            default: detent = .large
            }
        }
        .sheet(item: $reporting) { SharedReportSheet(subject: $0) }
    }

    // MARK: The invite

    @ViewBuilder private func invite(_ info: SharedLinkInfo) -> some View {
        cover(info.collection.title)
        Text(verbatim: info.collection.title)
            .font(.miraPageTitle)
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("shared.join.title")
        invitedLine(info)
            .font(Sans.font(size: 16, weight: 600))
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("shared.join.invited")
        HStack(spacing: 8) {
            Text("\(info.collection.memberCount) members")
            Circle().frame(width: 3, height: 3).accessibilityHidden(true)
            Text("\(info.collection.pageCount) pages")
        }
        .font(.miraCaption)
        .foregroundStyle(Palette.textSecondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shared.join.counts")
        .padding(.bottom, 8)
        if Account.shared.isSignedIn {
            primary("Join", id: "shared.join.join") {
                Task { await join.join(permit: { true }) }
            }
        } else {
            primary("Sign in with Apple to join", id: "shared.join.signIn") {
                Task { await join.join(permit: { await Account.shared.permit() }) }
            }
        }
        notNow
        report
    }

    /// Report the collection before joining: the link's token alone (api
    /// #188). Signed out, the sign-in sheet first; its Not now reports nothing.
    private var report: some View {
        Button {
            Task {
                if !Account.shared.isSignedIn {
                    guard await Account.shared.permit() else { return }
                }
                reporting = .link(join.token)
            }
        } label: {
            Label("Report", systemImage: "flag")
                .font(Sans.font(size: 14, weight: 600))
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(join.step == .joining)
        .accessibilityIdentifier("shared.join.report")
    }

    private func invitedLine(_ info: SharedLinkInfo) -> Text {
        switch (info.collection.ownerName, info.role) {
        case (let owner?, .viewer): return Text("\(owner) invited you to view")
        case (let owner?, _): return Text("\(owner) invited you to add pages")
        case (nil, .viewer): return Text("You're invited to view")
        case (nil, _): return Text("You're invited to add pages")
        }
    }

    /// The cover snapshot, from its 1 h URL once; the placeholder without one.
    private func cover(_ title: String) -> some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0xE9E0D8), Color(hex: 0xD9CBBE)], startPoint: .topLeading,
                           endPoint: .bottomTrailing)
            if let data = join.cover, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .accessibilityLabel(Text(verbatim: title))
                    .accessibilityIdentifier("shared.join.cover")
            } else {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    // MARK: "How should others see you?"

    private var nameStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How should others see you?")
                .font(.miraPageTitle)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shared.name.title")
            Text("Your name shows on the pages you add and in the members list.")
                .font(Sans.font(size: 14, weight: 500))
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            SharedTextField(placeholder: "Your name", text: $name, focused: $focused, id: "shared.name.field",
                            contentType: .name)
                .onSubmit(sendName)
                .task { focused = true }
            if join.nameRefused {
                Text(SharedProblemText.text(.invalidName))
                    .font(Sans.font(size: 14, weight: 600))
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("shared.create.problem")
            }
            CommunityRulesLine()
            primary("Continue", id: "shared.name.continue", enabled: SharedNaming.displayName(name) != nil,
                    action: sendName)
            notNow
        }
    }

    private func sendName() {
        guard SharedNaming.displayName(name) != nil, join.step == .name else { return }
        Task { await join.join(name: name) }
    }

    // MARK: Problems

    private func problemView(_ problem: JoinProblem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text(Self.text(problem))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shared.join.problem")
            } icon: {
                Image(systemName: problem == .offline ? "wifi.slash" : "exclamationmark.circle")
            }
            .font(Sans.font(size: 17, weight: 600))
            .foregroundStyle(Palette.ink)
            .padding(.top, 8)
            if problem.canRetry {
                primary("Try again", id: "shared.join.retry") { Task { await join.retry() } }
            }
            Button { dismiss() } label: { Text("OK").frame(maxWidth: .infinity) }
                .buttonStyle(SoftPill())
                .accessibilityIdentifier("shared.join.ok")
        }
    }

    /// Why a link did not let the writer in (design.md 1.2).
    static func text(_ problem: JoinProblem) -> String {
        switch problem {
        case .linkGone(let owner?):
            let name = SharedPeople.firstName(owner)
            return String(appCopy: "This link no longer works. Ask \(name) for a new one.")
        case .linkGone(nil): return String(appCopy: "This link no longer works. Ask whoever sent it for a new one.")
        case .cannotJoin: return String(appCopy: "You can't join this collection.")
        case .full: return String(appCopy: "This collection is full.")
        case .tooMany: return String(appCopy: "You can be in up to 100 shared collections.")
        case .suspended: return String(appCopy: "Your sharing is suspended.")
        case .rateLimited: return SharedProblemText.text(.rateLimited)
        case .offline: return String(appCopy: "You're offline. Connect and try again.")
        case .failed: return SharedProblemText.text(.failed)
        }
    }

    // MARK: Buttons

    private func primary(_ title: LocalizedStringKey, id: String, enabled: Bool = true,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if join.step == .joining { ProgressView().tint(Palette.onInk) } else { Text(title) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PrimaryPill())
        .disabled(!enabled || join.step == .joining)
        .accessibilityIdentifier(id)
    }

    private var notNow: some View {
        Button { dismiss() } label: { Text("Not now").frame(maxWidth: .infinity) }
            .buttonStyle(SoftPill())
            .accessibilityIdentifier("shared.join.notNow")
    }
}

/// "Join with a link" (design.md 1.2): after installing the app, the
/// writer pastes the link they were sent, in either form. A `PasteButton`,
/// so iOS shows no paste prompt.
struct JoinWithLinkSheet: View {
    var onToken: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var notALink = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Join with a link")
                .font(.miraPageTitle)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shared.paste.title")
            Text("Copy the link you were sent, then paste it here.")
                .font(Sans.font(size: 14, weight: 500))
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            PasteButton(supportedContentTypes: [.url, .plainText], payloadAction: paste)
                .buttonBorderShape(.capsule)
                .tint(Palette.ink)
                .accessibilityIdentifier("shared.paste.button")
            if notALink {
                Text("That isn't a MiraNote link.")
                    .font(Sans.font(size: 14, weight: 600))
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("shared.paste.problem")
            }
            Button { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                .buttonStyle(SoftPill())
                .accessibilityIdentifier("shared.paste.cancel")
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
        .presentationDetents([.medium])
        .preferredColorScheme(.light)
    }

    private func paste(_ providers: [NSItemProvider]) {
        Task { @MainActor in
            var texts: [String] = []
            for provider in providers { if let text = await Self.text(of: provider) { texts.append(text) } }
            guard let token = texts.lazy.compactMap(SharedLinkToken.token(inText:)).first else {
                withAnimation { notALink = true }
                return
            }
            onToken(token)
            dismiss()
        }
    }

    /// A pasted URL, or pasted text.
    private static func text(of provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { done in
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url?.absoluteString) }
            } else if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { text, _ in done.resume(returning: text) }
            } else {
                done.resume(returning: nil)
            }
        }
    }
}
