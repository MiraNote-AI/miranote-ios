import MiraNoteKit
import SwiftUI

/// Journal detail (v2.1): a two-column grid of page covers grouped by the
/// month of the memory date. Tap opens reading mode; long-press offers
/// move / delete (delete goes to the 30-day bin, the only delete path).
struct CollectionDetailView: View {
    var viewModel: HomeViewModel
    let collectionID: MemoryCollection.ID
    var onBack: () -> Void = {}
    var onOpenNote: (Memory) -> Void = { _ in }
    /// "+ New memory": the editor on a blank page, filed in this journal.
    var onNewMemory: () -> Void = {}

    @Environment(\.theme) private var theme
    @State private var datingNote: Memory?
    /// The page "Share to..." picks a shared collection for (ios #317),
    /// or "Make together..." does (ios #340).
    @State private var sharing: ShareToRequest?
    /// A page just deleted that has shared copies: asks about them (ios #320).
    @State private var deletedWithCopies: Memory?
    @State private var pickedDate = Date.now

    private var collection: MemoryCollection? {
        viewModel.collection(collectionID)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                if monthGroups.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 24))
                            .foregroundStyle(theme.muted(Palette.textSecondary))
                        Text("This journal is still empty -- start a memory below.")
                            .font(.miraBody)
                            .foregroundStyle(theme.muted(Palette.textSecondary))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                }
                ForEach(monthGroups, id: \.label) { group in
                    section(group)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .safeAreaInset(edge: .top) {
            header
        }
        .sheet(item: $datingNote) { note in
            VStack(spacing: 16) {
                Text("When is this memory from?")
                    .font(.miraPageTitle)
                    .foregroundStyle(Palette.ink)
                DatePicker("Memory date", selection: $pickedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(Palette.forest)
                Button {
                    viewModel.setMemoryDate(note.id, in: collectionID, to: pickedDate)
                    datingNote = nil
                } label: {
                    Text("Done")
                        .font(.miraPill)
                        .foregroundStyle(Palette.onInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Palette.action))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("date.done")
            }
            .padding(18)
            .presentationDetents([.medium])
            // A system sheet: light whatever the theme.
            .preferredColorScheme(.light)
        }
        .sheet(item: $sharing) { ShareToSheet(memory: $0.memory, together: $0.together) }
        .sharedCopiesQuestion(for: $deletedWithCopies)
        .safeAreaInset(edge: .bottom) {
            Button(action: onNewMemory) {
                Text("+ New memory")
                    .font(.miraPill)
                    .foregroundStyle(theme.onSmallButton(Palette.onInk))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(theme.smallButton))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("note.add")
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.bottom, 6)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Home")
                }
            }
            .buttonStyle(SoftPill())
            Spacer()
            VStack(spacing: 1) {
                Text(collection?.title ?? "")
                    .font(.miraScreenTitle)
                    .foregroundStyle(theme.ink)
                Text("\(collection?.memories.count ?? 0) pages")
                    .font(.miraCaption)
                    .foregroundStyle(theme.muted(Palette.textSecondary))
            }
            Spacer()
            // Balances the leading pill so the title stays centered.
            Color.clear.frame(width: 64, height: 1)
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.vertical, 8)
        .background(theme.background.opacity(0.94))
    }

    // MARK: Month groups (by memory date, newest first)

    private struct MonthGroup {
        let label: String
        let memories: [Memory]
    }

    private var monthGroups: [MonthGroup] {
        guard let memories = collection?.memories else { return [] }
        let sorted = memories.sorted { $0.memoryDate > $1.memoryDate }
        var order: [String] = []
        var buckets: [String: [Memory]] = [:]
        for memory in sorted {
            let label = AppDateFormat.string(from: memory.memoryDate, template: "MMMMyyyy").uppercased()
            if buckets[label] == nil { order.append(label) }
            buckets[label, default: []].append(memory)
        }
        return order.map { MonthGroup(label: $0, memories: buckets[$0] ?? []) }
    }

    @ViewBuilder private func section(_ group: MonthGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.label)
                .font(Sans.font(size: 13, weight: 500))
                .kerning(1.6)
                .foregroundStyle(theme.muted(Palette.textSecondary))

            // Top-aligned: a draft's tag can drop under a long date and make
            // its card taller than the one beside it.
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12, alignment: .top),
                    GridItem(.flexible(), spacing: 12, alignment: .top)
                ],
                spacing: 14
            ) {
                ForEach(group.memories) { memory in
                    cover(memory)
                }
            }
        }
    }

    private func cover(_ memory: Memory) -> some View {
        Button {
            onOpenNote(memory)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                PageCoverView(memory: memory, coverWidth: 164, coverHeight: 190)
                // The cover already says the title; the caption says when,
                // and whether the page still waits for Save (#137). A date
                // too long to share its line with the tag keeps the line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { caption(memory) }
                    VStack(alignment: .leading, spacing: 4) { caption(memory) }
                }
            }
            // The cover itself ignores touches (Color.clear + hit-disabled
            // page), so give the whole label a tappable shape.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("note.\(memory.title)")
        .accessibilityValue(memory.isDraft ? String(appCopy: "Draft") : "")
        .contextMenu {
            Button {
                pickedDate = memory.memoryDate
                datingNote = memory
            } label: {
                Label("Change date", systemImage: "calendar")
            }
            if SharedCollections.engine != nil, !memory.isDraft {
                Button { sharing = ShareToRequest(memory: memory, together: false) } label: {
                    Label("Share to...", systemImage: "person.2")
                }
                Button { sharing = ShareToRequest(memory: memory, together: true) } label: {
                    Label("Make together...", systemImage: "person.2.badge.plus")
                }
            }
            ForEach(otherCollections) { destination in
                Button {
                    viewModel.move(memory.id, from: collectionID, to: destination.id)
                } label: {
                    Label("Move to \(destination.title)", systemImage: "arrow.turn.up.right")
                }
            }
            Button(role: .destructive) {
                viewModel.deleteNote(memory.id, from: collectionID)
                if SharedCollections.engine?.copies(of: memory.id).isEmpty == false { deletedWithCopies = memory }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder private func caption(_ memory: Memory) -> some View {
        Text(CaptionDate.string(for: memory.memoryDate))
            .font(.miraCaption)
            .foregroundStyle(theme.muted(Palette.textSecondary))
            .lineLimit(1)
        if memory.isDraft { DraftTag() }
    }

    private var otherCollections: [MemoryCollection] {
        viewModel.collections.filter { $0.id != collectionID }
    }
}

/// A page left without Save (#137): the SoftPill's paper capsule at
/// caption size. VoiceOver hears it as the cover's value instead.
private struct DraftTag: View {
    var body: some View {
        Text("Draft")
            .font(.miraCaption)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(Palette.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline))
            .accessibilityHidden(true)
    }
}
