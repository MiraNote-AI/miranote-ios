import MiraNoteKit
import SwiftUI

/// What a report is about (design.md 11, ios #322): a page in the reader,
/// a member in the members list, or a collection from its share link
/// before joining (api #188: the token alone, no collection id).
@MainActor
struct SharedReportSubject: Identifiable {
    enum Kind { case page, member, link }

    let id = UUID()
    let kind: Kind
    var collectionID: UUID?
    var pageID: UUID?
    /// The person reported: the page's author or the member. None for a link.
    var userID: String?
    /// Their first name as the collection shows it, for "Block Ann".
    var name: String?
    /// The collection's title when the writer owns it: a block removes them there too.
    var ownedTitle: String?
    var linkToken: String?

    static func page(_ page: SharedPage, in collection: SharedCollection) -> Self {
        Self(kind: .page, collectionID: collection.id, pageID: page.id, userID: page.author,
             name: SharedNames.first(page.author, in: collection), ownedTitle: owned(collection))
    }

    static func member(_ member: SharedMember, in collection: SharedCollection) -> Self {
        Self(kind: .member, collectionID: collection.id, userID: member.userID,
             name: SharedNames.first(member.userID, in: collection), ownedTitle: owned(collection))
    }

    static func link(_ token: String) -> Self {
        Self(kind: .link, linkToken: token)
    }

    private static func owned(_ collection: SharedCollection) -> String? {
        collection.role == .owner ? collection.title : nil
    }

    func report(_ reason: SharedReportReason, note: String) -> SharedReport {
        if let collectionID {
            return SharedReport(collectionID: collectionID, pageID: pageID, userID: userID, reason: reason,
                                note: note)
        }
        return SharedReport(linkToken: linkToken ?? "", reason: reason, note: note)
    }

    /// After the report, the sheet offers to block the person: someone
    /// other than the writer, and not from a link (no user id there).
    var blockTarget: SharedBlockTarget? {
        guard let userID, let name, userID != SharedCollections.me,
              !SharedCollections.blockedUserIDs.contains(userID) else { return nil }
        return SharedBlockTarget(userID: userID, name: name, ownedTitle: ownedTitle)
    }
}

/// Report (design.md 11): the reason, an optional note of up to 500
/// characters, then Send, a direct call the sheet waits for. "Thanks.
/// We'll look at this within 24 hours." follows, with "Block Ann" when the
/// report was about someone else. A failure says why and can be sent again.
struct SharedReportSheet: View {
    let subject: SharedReportSubject

    @Environment(\.dismiss) private var dismiss
    @State private var reason: SharedReportReason?
    @State private var note = ""
    @State private var sending = false
    @State private var problem: SharingProblem?
    @State private var sent = false
    /// Offered after the report: who "Block <name>" blocks.
    @State private var offered: SharedBlockTarget?
    @State private var blocking: SharedBlockTarget?
    @State private var busy: String?
    @FocusState private var noteFocused: Bool

    private var length: Int { SharedReport.noteLength(note) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if sent { thanks } else { form }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.paper)
        .presentationDetents([.large])
        // A system sheet: light whatever the theme, as the journal's.
        .preferredColorScheme(.light)
        .interactiveDismissDisabled(sending || busy != nil)
        .sharedBlockConfirm($blocking, busy: $busy) { dismiss() }
    }

    // MARK: The report

    @ViewBuilder private var form: some View {
        Text(title)
            .font(.miraPageTitle)
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("shared.report.title")
        Text("Only the MiraNote team sees reports.")
            .font(Sans.font(size: 14, weight: 500))
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 0) {
            ForEach(SharedReportReason.allCases, id: \.self) { choice in
                reasonRow(choice)
                if choice != SharedReportReason.allCases.last {
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                }
            }
        }
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF6F4EF)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color(hex: 0xD8D5C9), lineWidth: 1))
        noteField
        if let problem {
            Text(Self.text(problem))
                .font(Sans.font(size: 14, weight: 600))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("shared.report.problem")
        }
        HStack(spacing: 10) {
            Button { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                .buttonStyle(SoftPill())
                .disabled(sending)
                .accessibilityIdentifier("shared.report.cancel")
            Button(action: send) {
                Group {
                    if sending {
                        ProgressView().tint(Palette.onInk)
                    } else if problem == nil {
                        Text("Send")
                    } else {
                        Text("Try again")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryPill())
            .disabled(reason == nil || length > SharedReport.noteLimit || sending)
            .accessibilityIdentifier("shared.report.send")
        }
        .padding(.top, 6)
    }

    private var title: String {
        switch subject.kind {
        case .page: return String(appCopy: "Report this page")
        case .member: return String(appCopy: "Report \(subject.name ?? String(appCopy: "A member"))")
        case .link: return String(appCopy: "Report this collection")
        }
    }

    private func reasonRow(_ choice: SharedReportReason) -> some View {
        Button {
            reason = choice
        } label: {
            HStack(spacing: 12) {
                Text(Self.label(choice))
                    .font(Sans.font(size: 16, weight: 600))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsRadio(isOn: reason == choice)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sending)
        .accessibilityAddTraits(reason == choice ? [.isSelected] : [])
        .accessibilityIdentifier("shared.report.reason.\(choice.rawValue)")
    }

    private var noteField: some View {
        VStack(alignment: .trailing, spacing: 4) {
            TextField("Add a note (optional)", text: $note, axis: .vertical)
                .lineLimit(3...6)
                .font(Sans.font(size: 16, weight: 500))
                .foregroundStyle(Palette.ink)
                .tint(Palette.ink)
                .focused($noteFocused)
                .disabled(sending)
                .accessibilityIdentifier("shared.report.note")
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0xF6F4EF)))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xD8D5C9), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 14))
                .onTapGesture { noteFocused = true }
            // The server's count: Unicode scalars, after trimming.
            Text(verbatim: "\(length)/\(SharedReport.noteLimit)")
                .font(.miraCaption)
                .monospacedDigit()
                .foregroundStyle(length > SharedReport.noteLimit ? Color(hex: 0xC4382F) : Palette.textSecondary)
                .accessibilityIdentifier("shared.report.count")
        }
    }

    // MARK: Thanks, and Block

    @ViewBuilder private var thanks: some View {
        Label {
            Text("Thanks. We'll look at this within 24 hours.")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("shared.report.thanks")
        } icon: {
            Image(systemName: "checkmark.circle")
        }
        .font(Sans.font(size: 17, weight: 600))
        .foregroundStyle(Palette.ink)
        .padding(.top, 8)
        if let offered {
            Button { blocking = offered } label: {
                Group {
                    if busy == offered.userID {
                        ProgressView()
                    } else {
                        Text("Block \(offered.name)")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(SoftPill())
            .disabled(busy != nil)
            .accessibilityIdentifier("shared.report.block")
        }
        Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
            .buttonStyle(PrimaryPill())
            .disabled(busy != nil)
            .accessibilityIdentifier("shared.report.done")
    }

    // MARK: Sending

    private func send() {
        guard let engine = SharedCollections.engine, let reason, length <= SharedReport.noteLimit, !sending else {
            return
        }
        guard SharedCollections.online else {
            problem = .offline
            return
        }
        sending = true
        problem = nil
        noteFocused = false
        Task {
            do {
                try await engine.report(subject.report(reason, note: note))
                offered = subject.blockTarget
                withAnimation { sent = true }
            } catch {
                problem = SharingProblem(error)
            }
            sending = false
        }
    }

    static func label(_ reason: SharedReportReason) -> LocalizedStringKey {
        switch reason {
        case .spam: return "Spam"
        case .sexual: return "Nudity or sexual content"
        case .harassment: return "Harassment or hate"
        case .violence: return "Violence or self-harm"
        case .other: return "Other"
        }
    }

    /// Why a report or a block did not go, in the writer's words.
    static func text(_ problem: SharingProblem) -> String {
        problem == .offline ? String(appCopy: "You're offline. Connect and try again.")
            : SharedProblemText.text(problem)
    }
}

/// Someone the writer may block (design.md 11): "Block Ann".
struct SharedBlockTarget: Identifiable, Equatable {
    let userID: String
    /// Their first name.
    let name: String
    /// The collection it was asked from, when the writer owns it: the
    /// block removes them from it (api #187).
    let ownedTitle: String?

    var id: String { userID }
}

extension View {
    /// "Block Ann?" with what it does (design.md 11), then the block itself:
    /// a direct call (`busy` holds the person meanwhile). A failure says why.
    func sharedBlockConfirm(_ target: Binding<SharedBlockTarget?>, busy: Binding<String?>,
                            onBlocked: @escaping () -> Void = {}) -> some View {
        modifier(SharedBlockConfirm(target: target, busy: busy, onBlocked: onBlocked))
    }
}

private struct SharedBlockConfirm: ViewModifier {
    @Binding var target: SharedBlockTarget?
    @Binding var busy: String?
    let onBlocked: () -> Void
    @State private var failure: (target: SharedBlockTarget, problem: SharingProblem)?

    func body(content: Content) -> some View {
        content
            .alert(target.map { String(appCopy: "Block \($0.name)?") } ?? "",
                   isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                   presenting: target) { shown in
                Button("Cancel", role: .cancel) {}
                Button("Block", role: .destructive) { block(shown) }
                    .accessibilityIdentifier("shared.block.confirm")
            } message: { shown in
                Text(Self.message(shown))
            }
            .alert(failure.map { String(appCopy: "Couldn't block \($0.target.name)") } ?? "",
                   isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                if let failure { Text(SharedReportSheet.text(failure.problem)) }
            }
    }

    /// What blocking does, and in the writer's own collection, that they leave it.
    static func message(_ target: SharedBlockTarget) -> String {
        let what = String(appCopy: "You won't see their pages, and they can't join collections you own.")
        guard let title = target.ownedTitle else { return what }
        return what + " " + String(appCopy: "They'll also be removed from \(title).")
    }

    private func block(_ shown: SharedBlockTarget) {
        guard let engine = SharedCollections.engine, busy == nil else { return }
        guard SharedCollections.online else {
            failure = (shown, .offline)
            return
        }
        busy = shown.userID
        Task {
            do {
                try await engine.block(shown.userID)
                busy = nil
                onBlocked()
            } catch {
                busy = nil
                failure = (shown, SharingProblem(error))
            }
        }
    }
}
