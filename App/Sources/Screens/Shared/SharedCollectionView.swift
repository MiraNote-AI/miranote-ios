import MiraNoteKit
import SwiftUI

/// A shared collection (ios #319, design.md 1.5 and 5.3): the journal
/// screen's grid of page covers by month, each card with who added it,
/// who is adding to it now (a page made together, ios #340) and how its
/// upload stands; the members entry in the header; pull to refresh, and a
/// pull every 15 s while it is on screen.
struct SharedCollectionView: View {
    let collectionID: UUID

    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var showsMembers = false
    /// A refused page, while its alert is up: why, and Try again or
    /// Remove for the writer's own (ios #321).
    @State private var failure: (page: SharedPage, reason: String)?
    /// Delete for everyone, asked of this page (ios #321).
    @State private var deleting: SharedPage?

    private var engine: SharingEngine? { SharedCollections.engine }
    private var collection: SharedCollection? { engine?.library.collection(collectionID) }
    private var blocked: Set<String> { SharedCollections.blockedUserIDs }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                if !SharedCollections.online { offline }
                let groups = monthGroups
                if groups.isEmpty {
                    Text("No pages here yet.")
                        .font(.miraBody)
                        .foregroundStyle(theme.muted(Palette.textSecondary))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 120)
                }
                ForEach(groups, id: \.label) { group in
                    section(group)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.bottom, 24)
        }
        // On the scroll view alone: on the whole screen it would replace
        // the header buttons' own.
        .accessibilityIdentifier("shared.collection.screen")
        .refreshable { await engine?.pull(.refresh) }
        .screenBackground()
        .safeAreaInset(edge: .top) { header }
        .safeAreaInset(edge: .bottom) { newPage }
        .sheet(isPresented: $showsMembers) {
            SharedMembersSheet(collectionID: collectionID)
        }
        .alert(failure.map { SharedPageBadge.failureDetail($0.reason) } ?? "",
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            if let page = failure?.page, page.author == SharedCollections.me {
                // Suspended (api #178): trying again cannot work.
                if failure?.reason != "suspended" {
                    Button("Try again") { engine?.retryPage(page.id, in: collectionID) }
                }
                Button("Remove", role: .destructive) { engine?.removePage(page.id, in: collectionID) }
            }
            Button("OK", role: .cancel) {}
        }
        .sharedDeletePageAlert($deleting, in: collection)
        .onAppear {
            engine?.watch(collectionID)
            #if DEBUG
            UITestSharedStory.collectionAppeared()
            #endif
        }
        .onDisappear { engine?.watch(nil) }
        // Removed or deleted while open: back to Home, which says so.
        .onChange(of: collection == nil) { _, gone in
            if gone { dismiss() }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Home")
                }
            }
            .buttonStyle(SoftPill())
            .accessibilityIdentifier("shared.back")
            Spacer()
            VStack(spacing: 1) {
                Text(collection?.title ?? "")
                    .font(.miraScreenTitle)
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                Text("\(collection?.visiblePages(hiding: blocked).count ?? 0) pages")
                    .font(.miraCaption)
                    .foregroundStyle(theme.muted(Palette.textSecondary))
            }
            Spacer()
            Button { showsMembers = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(verbatim: "\(collection?.members.count ?? 0)")
                }
            }
            .buttonStyle(SoftPill())
            .accessibilityLabel("Members")
            .accessibilityValue(Text(verbatim: "\(collection?.members.count ?? 0)"))
            .accessibilityIdentifier("shared.members")
            // Invite and Rename (ios #317).
            if let collection { SharedCollectionMenu(collection: collection) }
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.vertical, 8)
        .background(theme.background.opacity(0.94))
    }

    /// "+" (design.md 1.4, 1.6): the editor on a new page, saved here, for
    /// the owner and editors: "New page", the writer's own (ios #320), or
    /// "New page together" (ios #340). The journal's "+ New memory" pill.
    @ViewBuilder private var newPage: some View {
        if collection?.role.canAdd == true {
            Menu {
                Button { SharedCollectionOpener.shared.newPage = (collectionID, false) } label: {
                    Label("New page", systemImage: "doc")
                }
                Button { SharedCollectionOpener.shared.newPage = (collectionID, true) } label: {
                    Label("New page together", systemImage: "person.2")
                }
            } label: {
                Text("+ New memory")
                    .font(.miraPill)
                    .foregroundStyle(theme.onSmallButton(Palette.onInk))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(theme.smallButton))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shared.add")
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.bottom, 6)
        }
    }

    /// Design 5.3's "Offline, reading" banner.
    private var offline: some View {
        Label("Showing what's on this phone", systemImage: "wifi.slash")
            .font(.miraCaption)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(theme.promptFill))
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("shared.offline")
    }

    // MARK: Month groups (by memory date, newest first), as in a journal

    private struct MonthGroup {
        let label: String
        let pages: [SharedPage]
    }

    private var monthGroups: [MonthGroup] {
        let pages = (collection?.visiblePages(hiding: blocked) ?? [])
            .sorted { $0.doc.memory.memoryDate > $1.doc.memory.memoryDate }
        var order: [String] = []
        var buckets: [String: [SharedPage]] = [:]
        for page in pages {
            let label = AppDateFormat.string(from: page.doc.memory.memoryDate, template: "MMMMyyyy").uppercased()
            if buckets[label] == nil { order.append(label) }
            buckets[label, default: []].append(page)
        }
        return order.map { MonthGroup(label: $0, pages: buckets[$0] ?? []) }
    }

    private func section(_ group: MonthGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.label)
                .font(Sans.font(size: 13, weight: 500))
                .kerning(1.6)
                .foregroundStyle(theme.muted(Palette.textSecondary))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top),
                                GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 14) {
                ForEach(group.pages) { page in
                    if let collection { card(page, in: collection) }
                }
            }
        }
    }

    // MARK: A page's card

    private func card(_ page: SharedPage, in collection: SharedCollection) -> some View {
        let state = engine?.library.state(of: page, in: collectionID, online: SharedCollections.online) ?? .synced
        let byline = SharedNames.cardLine(page, in: collection, hiding: blocked)
        let adding = SharedNames.adding(engine?.editors(of: page.id, in: collectionID) ?? [], in: collection)
        let draft = engine?.draft(of: page.id) != nil
        return NavigationLink(value: SharedPageRoute(collectionID: collectionID, pageID: page.id)) {
            VStack(alignment: .leading, spacing: 5) {
                PageCoverView(memory: page.memory(hiding: blocked), coverWidth: 164, coverHeight: 190)
                    .overlay(alignment: .topTrailing) {
                        SharedPageBadge(state: state, isNew: page.isNew)
                            .padding(8)
                    }
                SharedAuthorChip(names: byline)
                captions(adding: adding, draft: draft, state: state)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if engine?.canDelete(page, in: collection) == true {
                Button(role: .destructive) { deleting = page } label: {
                    Label("Delete for everyone", systemImage: "trash")
                }
            }
        }
        // Before the overlay: on the whole card it would replace the
        // refused dot's own identifier.
        .accessibilityIdentifier("shared.page.\(page.doc.memory.title)")
        .accessibilityValue(SharedPageBadge.accessibilityValue(byline: byline, state: state, isNew: page.isNew,
                                                               adding: adding, draft: draft))
        // A refused page's dot opens its detail (design 5.3).
        .overlay(alignment: .topTrailing) {
            if case .failed(let reason) = state {
                Button { failure = (page, reason) } label: {
                    Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(SharedPageBadge.failureDetail(reason)))
                .accessibilityIdentifier("shared.page.failure")
            }
        }
    }
}

extension SharedCollectionView {
    /// Under a card's author: who is adding to it now (ios #340), the
    /// writer's own draft of a page made together (ios #340), then how its
    /// upload stands.
    @ViewBuilder func captions(adding: String?, draft: Bool, state: SharedPageState) -> some View {
        if let adding {
            Text(verbatim: adding)
                .font(.miraCaption)
                .foregroundStyle(theme.muted(Palette.textSecondary))
                .lineLimit(2)
        }
        if draft {
            Text("Draft")
                .font(.miraCaption)
                .foregroundStyle(theme.muted(Palette.textSecondary))
        }
        if let status = SharedPageBadge.caption(state) {
            Text(status)
                .font(.miraCaption)
                .foregroundStyle(theme.muted(Palette.textSecondary))
                .lineLimit(2)
        }
    }
}

/// Who a card says added the page: "Sam", or "Ann + Sam" on a together
/// page, after their initials (design.md 1.5).
struct SharedAuthorChip: View {
    let names: [String]
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: -5) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Text(verbatim: SharedPeople.initial(name))
                        .font(Sans.font(size: 11, weight: 700, scaled: false))
                        .foregroundStyle(Palette.onInk)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Palette.forest))
                        .overlay(Circle().strokeBorder(Palette.onInk, lineWidth: 1))
                }
            }
            Text(verbatim: names.joined(separator: " + "))
                .font(.miraCaption)
                .foregroundStyle(theme.ink)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: names.joined(separator: " + ")))
    }
}
