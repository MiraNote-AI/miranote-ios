import MiraNoteKit
import SwiftUI

/// Settings > Blocked people (design.md 11, ios #322): whom the writer
/// blocked, newest first, as the server lists them (route 20), each with
/// Unblock. Unblocking shows their pages again where this phone still has
/// them; someone the block removed from the writer's own collections stays
/// out, as on the server.
struct BlockedPeopleView: View {
    var onBack: () -> Void = {}

    @Environment(\.theme) private var theme
    @State private var people: [BlockedUser]?
    @State private var problem: SharingProblem?
    @State private var unblocking: String?
    @State private var failure: (name: String, problem: SharingProblem)?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("People you block can't join collections you own, and you don't see their pages.")
                    .font(Sans.font(size: 15, weight: 500))
                    .foregroundStyle(theme.muted(SettingsStyle.intro))
                    .fixedSize(horizontal: false, vertical: true)
                content
                    .padding(.top, 22)
            }
            .padding(.horizontal, SettingsStyle.inset)
            .padding(.top, 22)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .safeAreaInset(edge: .top, spacing: 0) {
            SettingsHeader(title: "Blocked people", onBack: onBack)
        }
        .task { await load() }
        .alert(failure.map { String(appCopy: "Couldn't unblock \($0.name)") } ?? "",
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            if let failure { Text(SharedReportSheet.text(failure.problem)) }
        }
    }

    @ViewBuilder private var content: some View {
        if let problem {
            VStack(alignment: .leading, spacing: 12) {
                Text(SharedReportSheet.text(problem))
                    .font(Sans.font(size: 15, weight: 600))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.blocked.problem")
                Button("Try again") { Task { await load() } }
                    .buttonStyle(SoftPill())
                    .accessibilityIdentifier("settings.blocked.retry")
            }
        } else if let people, people.isEmpty {
            Text("You haven't blocked anyone.")
                .font(Sans.font(size: 15, weight: 500))
                .foregroundStyle(theme.muted(SettingsStyle.note))
                .accessibilityIdentifier("settings.blocked.empty")
        } else if let people {
            VStack(spacing: 0) {
                ForEach(people, id: \.userID) { person in
                    row(person)
                    if person.userID != people.last?.userID {
                        Rectangle().fill(Palette.hairline).frame(height: 1)
                    }
                }
            }
            .padding(.horizontal, 19)
            .settingsCard()
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("settings.blocked.loading")
        }
    }

    private func row(_ person: BlockedUser) -> some View {
        let name = Self.name(person)
        let first = SharedPeople.firstName(name)
        return HStack(spacing: 12) {
            Text(verbatim: SharedPeople.initial(name))
                .font(Sans.font(size: 15, weight: 700, scaled: false))
                .foregroundStyle(Palette.onInk)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Palette.forest))
                .accessibilityHidden(true)
            Text(verbatim: name)
                .font(Sans.font(size: 16, weight: 600))
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("settings.blocked.\(first)")
            Button { unblock(person, first) } label: {
                Group {
                    if unblocking == person.userID { ProgressView() } else { Text("Unblock") }
                }
                .frame(minWidth: 72)
            }
            .buttonStyle(SoftPill())
            .disabled(unblocking != nil)
            .accessibilityIdentifier("settings.blocked.\(first).unblock")
        }
        .frame(minHeight: 64)
    }

    /// Their name as they set it; "A member" without one.
    static func name(_ person: BlockedUser) -> String {
        let name = person.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? String(appCopy: "A member") : name
    }

    private func load() async {
        guard let engine = SharedCollections.engine else { return }
        problem = nil
        guard SharedCollections.online else {
            problem = .offline
            return
        }
        do {
            people = try await engine.blockedPeople()
        } catch {
            problem = SharingProblem(error)
        }
    }

    private func unblock(_ person: BlockedUser, _ first: String) {
        guard let engine = SharedCollections.engine, unblocking == nil else { return }
        guard SharedCollections.online else {
            failure = (first, .offline)
            return
        }
        unblocking = person.userID
        Task {
            do {
                try await engine.unblock(person.userID)
                withAnimation { people?.removeAll { $0.userID == person.userID } }
            } catch {
                failure = (first, SharingProblem(error))
            }
            unblocking = nil
        }
    }
}
