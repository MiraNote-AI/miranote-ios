import MiraNoteKit
import SwiftUI

/// "Share to..." on a saved journal page (design.md 1.1, 1.4), from the
/// reader and the collection grid's long-press menu: a shared collection
/// the writer may add to, or a new one. Picking one copies the page in
/// (`SharedCollections.addPage(_:to:)`, ios #320). A page too big to
/// share says so in place of the list, before anything is made or queued.
struct ShareToSheet: View {
    let memory: Memory

    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    /// Why the page cannot be shared, said in place of the list.
    @State private var problem: String?
    /// A copy is being made: the rows wait.
    @State private var adding = false

    /// The collections this writer can add pages to: owner or editor.
    private var collections: [SharedCollection] {
        SharedCollections.engine?.library.collections.filter(\.role.canAdd) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Share to...")
                .font(.miraPageTitle)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shareTo.title")
            Text(verbatim: memory.title)
                .font(.miraCaption)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .padding(.bottom, 10)
            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .accessibilityHidden(true)
                    Text(verbatim: problem)
                        .accessibilityIdentifier("shareTo.problem")
                }
                .font(.miraBody)
                .foregroundStyle(Palette.ink)
                // The paper fills the sheet, as the list does.
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        row(Text("New shared collection"), systemImage: "plus", id: "shareTo.new") { creating = true }
                        ForEach(collections) { collection in
                            row(Text(verbatim: collection.title), systemImage: "person.2.fill",
                                id: "shareTo.\(collection.title)") { add(to: collection.id) }
                        }
                    }
                }
                .disabled(adding)
                .opacity(adding ? 0.5 : 1)
            }
        }
        .padding(22)
        .onAppear {
            if SharedCopies.check(memory) != nil { problem = String(appCopy: "This page is too big to share.") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
        .presentationDetents([.medium, .large])
        // A system sheet: light whatever the theme, as the journal's.
        .preferredColorScheme(.light)
        .newSharedCollection(isPresented: $creating) { add(to: $0) }
    }

    private func row(_ title: Text, systemImage: String, id: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color(hex: 0xF6F4EF)))
                title
                    .font(Sans.font(size: 16, weight: 600))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.ink)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func add(to collectionID: UUID) {
        adding = true
        Task {
            do {
                try await SharedCollections.addPage(memory, to: collectionID)
                dismiss()
            } catch {
                problem = SharedCopies.text(error)
                adding = false
            }
        }
    }
}

/// The reader's "Share to..." circle, beside Share and Edit: only on a
/// saved journal page, and only where sharing exists.
struct ShareToButton: View {
    let memory: Memory
    @State private var shows = false

    var body: some View {
        if SharedCollections.engine != nil, !memory.isDraft {
            Button { shows = true } label: {
                Image(systemName: "person.2")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Palette.onInk)
                        .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share to...")
            .accessibilityIdentifier("reading.shareTo")
            .sheet(isPresented: $shows) { ShareToSheet(memory: memory) }
        }
    }
}
