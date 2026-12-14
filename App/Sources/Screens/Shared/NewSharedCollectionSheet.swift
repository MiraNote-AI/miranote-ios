import MiraNoteKit
import SwiftUI
import UIKit

extension View {
    /// "New shared collection" (design.md 1.1): the sign-in sheet first
    /// when signed out, then this sheet. `onCreated` gets the new
    /// collection once the sheet has gone.
    func newSharedCollection(isPresented: Binding<Bool>, onCreated: @escaping (UUID) -> Void = { _ in }) -> some View {
        modifier(NewSharedCollectionFlow(isPresented: isPresented, onCreated: onCreated))
    }
}

private struct NewSharedCollectionFlow: ViewModifier {
    @Binding var isPresented: Bool
    let onCreated: (UUID) -> Void
    @State private var showsSheet = false
    @State private var created: UUID?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, asked in
                guard asked else { return }
                Task {
                    // Not now on the sign-in sheet cancels only this.
                    if SharedCollections.engine != nil, await Account.shared.permit() {
                        showsSheet = true
                    } else {
                        isPresented = false
                    }
                }
            }
            .sheet(isPresented: $showsSheet, onDismiss: {
                isPresented = false
                if let created { onCreated(created) }
                created = nil
            }, content: {
                NewSharedCollectionSheet { created = $0 }
            })
    }
}

/// The first share asks "How should others see you?" (design.md 1.1 step
/// 2), with the community rules line (design.md 11); then, and every time
/// after, the collection's name. It is on Home at once, marked shared, and
/// the outbox makes it on the server.
struct NewSharedCollectionSheet: View {
    var onCreated: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var asksName: Bool
    @State private var name: String
    @State private var title = ""
    @State private var busy = false
    @State private var problem: SharingProblem?
    @FocusState private var focused: Bool

    init(onCreated: @escaping (UUID) -> Void) {
        self.onCreated = onCreated
        _asksName = State(initialValue: SharedCollections.engine?.needsDisplayName ?? false)
        // Sign in with Apple gives no name: the profile's is the best guess.
        _name = State(initialValue: LocalProfile.savedName(in: AppSettings.storeDefaults))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if asksName { nameStep } else { titleStep }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
        .presentationDetents([.large])
        // A system sheet: light whatever the theme, as the journal's.
        .preferredColorScheme(.light)
        .onAppear { focused = true }
    }

    private var nameStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("How should others see you?", id: "shared.name.title")
            note("Your name shows on the pages you add and in the members list.")
            SharedTextField(placeholder: "Your name", text: $name, focused: $focused, id: "shared.name.field",
                            contentType: .name)
                .onSubmit(saveName)
            problemLine
            CommunityRulesLine()
            buttons(primary: "Continue", id: "shared.name.continue",
                    enabled: SharedNaming.displayName(name) != nil, action: saveName)
        }
    }

    private var titleStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("New shared collection", id: "shared.create.title")
            note("Name it, then invite people.")
            SharedTextField(placeholder: "Lisbon, May", text: $title, focused: $focused, id: "shared.create.field")
                .onSubmit(create)
                // After the name step, the keyboard stays for this field.
                .task { focused = true }
            problemLine
            buttons(primary: "Create", id: "shared.create.done", enabled: SharedNaming.title(title) != nil,
                    action: create)
        }
    }

    private func heading(_ text: LocalizedStringKey, id: String) -> some View {
        Text(text)
            .font(.miraPageTitle)
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(id)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(Sans.font(size: 14, weight: 500))
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var problemLine: some View {
        if let problem {
            Text(SharedProblemText.text(problem))
                .font(Sans.font(size: 14, weight: 600))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("shared.create.problem")
        }
    }

    private func buttons(primary: LocalizedStringKey, id: String, enabled: Bool,
                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                .buttonStyle(SoftPill())
                .accessibilityIdentifier("shared.create.cancel")
            Button(action: action) {
                Group {
                    if busy { ProgressView().tint(Palette.onInk) } else { Text(primary) }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryPill())
            .disabled(!enabled || busy)
            .accessibilityIdentifier(id)
        }
        .padding(.top, 6)
    }

    /// Sent at once when the server answers, else by the outbox: offline,
    /// the writer goes on to the name of the collection.
    private func saveName() {
        guard let engine = SharedCollections.engine, SharedNaming.displayName(name) != nil, !busy else { return }
        busy = true
        problem = nil
        Task {
            do {
                try await engine.setDisplayName(name)
                withAnimation { asksName = false }
            } catch {
                problem = SharingProblem(error)
            }
            busy = false
        }
    }

    private func create() {
        guard let engine = SharedCollections.engine, SharedNaming.title(title) != nil else { return }
        do {
            onCreated(try engine.createCollection(named: title))
            dismiss()
        } catch {
            problem = SharingProblem(error)
        }
    }
}

/// "By sharing you agree to the community rules", the rules a link
/// (design.md 11).
struct CommunityRulesLine: View {
    var body: some View {
        Text(Self.line)
            .font(Sans.font(size: 13, weight: 500))
            .foregroundStyle(Palette.textSecondary)
            .tint(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("shared.rules")
    }

    private static var line: AttributedString {
        var line = AttributedString(String(appCopy: "By sharing you agree to the community rules."))
        let words = String(appCopy: "community rules")
        let range = line.range(of: words) ?? line.startIndex..<line.endIndex
        line[range].link = MiraNoteConfig.Legal.communityRules
        line[range].underlineStyle = .single
        line[range].foregroundColor = Palette.ink
        return line
    }
}

/// A sheet's text field: the profile sheet's 54 pt rounded field. A name
/// or a title, not prose: no autocorrection ("Ada Park" is not "Parking"),
/// words capitalized, and `.name` lets iOS offer the writer's own name.
struct SharedTextField: View {
    let placeholder: LocalizedStringKey
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let id: String
    var contentType: UITextContentType?

    var body: some View {
        TextField(placeholder, text: $text)
            .font(Sans.font(size: 16, weight: 500))
            .foregroundStyle(Palette.ink)
            .tint(Palette.ink)
            .focused(focused)
            .submitLabel(.done)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .textContentType(contentType)
            .accessibilityIdentifier(id)
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(hex: 0xF6F4EF))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xD8D5C9), lineWidth: 1))
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .onTapGesture { focused.wrappedValue = true }
    }
}
