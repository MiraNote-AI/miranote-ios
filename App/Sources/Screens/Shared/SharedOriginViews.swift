import MiraNoteKit
import SwiftUI

/// The journal reader's line for a page copied into shared collections
/// (design.md 1.4, 1.8): "Shared in Lisbon", and "Update?" once the page
/// was saved after the copy. Update asks first, then sends the page as it
/// is now as a new version of the copy: edits stay private until then.
/// Nothing without sharing, or for a page with no copy.
struct SharedOriginLine: View {
    let memory: Memory

    @Environment(\.theme) private var theme
    @State private var confirming = false
    @State private var updating = false
    @State private var problem: String?

    var body: some View {
        if let engine = SharedCollections.engine, !engine.copies(of: memory.id).isEmpty {
            let places = SharedCopies.places(of: memory.id)
            let stale = !engine.staleCopies(of: memory).isEmpty
            HStack(spacing: 6) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.muted(Palette.textSecondary))
                    .accessibilityHidden(true)
                Text(verbatim: String(appCopy: "Shared in \(places)"))
                    .font(.miraCaption)
                    .foregroundStyle(theme.muted(Palette.textSecondary))
                    .lineLimit(1)
                    .accessibilityIdentifier("reading.sharedIn")
                if updating {
                    ProgressView().controlSize(.mini)
                } else if stale {
                    Button("Update?") { confirming = true }
                        .font(Sans.font(size: 12, weight: 700))
                        .foregroundStyle(theme.ink)
                        .buttonStyle(.plain)
                        .minimumHitTarget()
                        .accessibilityIdentifier("reading.update")
                }
            }
            .alert(String(appCopy: "Update the copy in \(places)?"), isPresented: $confirming) {
                Button("Update") { update() }
                    .accessibilityIdentifier("reading.update.confirm")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Everyone in it will see this page as it is now.")
            }
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func update() {
        updating = true
        Task {
            do {
                try await SharedCopies.update(memory)
            } catch {
                problem = SharedCopies.text(error)
            }
            updating = false
        }
    }
}

extension View {
    /// After the journal's delete (design.md 1.8): "This page is also in
    /// Lisbon. Remove it there too?", Keep it there being the default. Set
    /// `deleted` to the page just put in the bin, if it has copies.
    func sharedCopiesQuestion(for deleted: Binding<Memory?>) -> some View {
        modifier(SharedCopiesQuestion(deleted: deleted))
    }
}

/// Asks once whether a deleted page's shared copies go too. Restoring the
/// page from the bin later shares nothing again.
private struct SharedCopiesQuestion: ViewModifier {
    @Binding var deleted: Memory?

    func body(content: Content) -> some View {
        let places = deleted.map { SharedCopies.places(of: $0.id) } ?? ""
        content.alert(String(appCopy: "This page is also in \(places). Remove it there too?"),
                      isPresented: Binding(get: { deleted != nil }, set: { if !$0 { deleted = nil } })) {
            Button("Keep it there", role: .cancel) {}
                .accessibilityIdentifier("shared.copies.keep")
            Button("Remove there too", role: .destructive) {
                if let deleted { SharedCollections.engine?.removeCopies(of: deleted.id) }
            }
            .accessibilityIdentifier("shared.copies.remove")
        }
    }
}
