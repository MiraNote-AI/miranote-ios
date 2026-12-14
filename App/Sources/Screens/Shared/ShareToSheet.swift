import MiraNoteKit
import SwiftUI

/// "Share to..." on a saved journal page (design.md 1.1, 1.4), from the
/// reader and the collection grid's long-press menu: a shared collection
/// the writer may add to, or a new one. Picking one hands the page to
/// `SharedCollections.addPage(_:to:)`, where IOS-5 (#320) copies it in.
struct ShareToSheet: View {
    let memory: Memory

    @Environment(\.dismiss) private var dismiss
    @State private var creating = false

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
            ScrollView {
                VStack(spacing: 0) {
                    row(Text("New shared collection"), systemImage: "plus", id: "shareTo.new") { creating = true }
                    ForEach(collections) { collection in
                        row(Text(verbatim: collection.title), systemImage: "person.2.fill",
                            id: "shareTo.\(collection.title)") { add(to: collection.id) }
                    }
                }
            }
        }
        .padding(22)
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
        SharedCollections.addPage(memory, to: collectionID)
        dismiss()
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
