import MiraNoteKit
import SwiftUI

/// What the reader adds for a shared page (design.md 1.5): the "Added
/// by" or "Made by" line, "Sam is adding to this page" while others edit
/// a page made together (design.md 2.3), and each element's author for
/// "Who added what".
struct SharedReading {
    var byline: String
    /// "Sam is adding to this page"; nil while nobody else edits it.
    var adding: String?
    /// Element id to its author's first name.
    var tags: [CanvasItem.ID: String]
    /// The toggle shows where more than one person added to the page.
    var offersWhoAddedWhat: Bool
    /// Bumped when the page's files have come down: the page redraws.
    var filesArrived = 0
    /// Delete for everyone, where the reader may (ios #321).
    var onDelete: (() -> Void)?
    /// Report, on a page someone else added (ios #322).
    var onReport: (() -> Void)?
    /// Edit, on a page made together, for those who edit it (ios #340).
    var onEdit: (() -> Void)?
    /// The writer's draft of it is kept on this phone, not saved (ios #340).
    var hasDraft = false
}

/// The reader's "Who added what" (design.md 1.5): on, each element wears
/// its author's name. Ink when on, as the export tiles.
struct WhoAddedWhatToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isOn.toggle() }
        } label: {
            Image(systemName: isOn ? "person.text.rectangle.fill" : "person.text.rectangle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn ? Palette.onInk : Palette.ink)
                .frame(width: 34, height: 34)
                .background(Circle().fill(isOn ? Palette.ink : Palette.onInk)
                    .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Who added what")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("reading.whoAddedWhat")
    }
}

/// The reader's buttons on a shared page: "Who added what" where more
/// than one person added to it (ios #319), Delete for everyone where the
/// reader may (ios #321), and Report on someone else's page (ios #322).
struct SharedReaderButtons: View {
    let shared: SharedReading
    @Binding var showsWhoAddedWhat: Bool

    var body: some View {
        if shared.offersWhoAddedWhat { WhoAddedWhatToggle(isOn: $showsWhoAddedWhat) }
        if let edit = shared.onEdit { circle("pencil", label: "Edit", id: "reading.edit", action: edit) }
        if let delete = shared.onDelete {
            circle("trash", label: "Delete for everyone", id: "reading.delete", action: delete)
        }
        if let report = shared.onReport {
            circle("flag", label: "Report", id: "reading.report", action: report)
        }
    }

    private func circle(_ symbol: String, label: LocalizedStringKey, id: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Palette.onInk)
                    .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// The lines under a shared page's title in the reader: "Added by" or
/// "Made by", then "Sam is adding to this page" while others edit a page
/// made together (ios #340), in the same type.
struct SharedReaderLines: View {
    let shared: SharedReading
    @Environment(\.theme) private var theme

    var body: some View {
        line(shared.byline, id: "reading.byline")
        if let adding = shared.adding { line(adding, id: "reading.adding") }
        if shared.hasDraft {
            line(String(appCopy: "Your draft is on this phone. Edit to finish it."), id: "reading.draft")
        }
    }

    private func line(_ text: String, id: String) -> some View {
        Text(verbatim: text)
            .font(.miraCaption)
            .foregroundStyle(theme.muted(Palette.textSecondary))
            .lineLimit(1)
            .accessibilityIdentifier(id)
    }
}

/// A shared page in the reader (ios #319): the page as drawn (a blocked
/// person's elements left out), marked seen, its files fetched now on any
/// network (`open`). A page made together is pulled every 10 s while it
/// is open (`SharingEngine.read`, ios #340): another member's save shows
/// in place, its files fetched as at opening, and "Sam is adding to this
/// page" comes and goes with their editor. Its owner and editors have
/// Edit, the full editor (`SharedPageEditor`); an own page has none.
struct SharedReadingView: View {
    let collectionID: UUID
    let pageID: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var filesArrived = 0
    @State private var deleting: SharedPage?
    @State private var reporting: SharedReportSubject?

    var body: some View {
        let blocked = SharedCollections.blockedUserIDs
        if let engine = SharedCollections.engine, let collection = engine.library.collection(collectionID),
           let page = collection.visiblePages(hiding: blocked).first(where: { $0.id == pageID }) {
            ReadingView(memory: page.memory(hiding: blocked), onBack: { dismiss() },
                        photoSaver: HomeFlow.makePhotoSaver(),
                        shared: Self.reading(page, in: collection, hiding: blocked, filesArrived: filesArrived,
                                             adding: SharedNames.adding(engine.editors(of: pageID, in: collectionID),
                                                                        in: collection),
                                             onDelete: engine.canDelete(page, in: collection)
                                                 ? { deleting = page } : nil,
                                             onReport: page.author == SharedCollections.me ? nil : {
                                                 reporting = .page(page, in: collection)
                                             },
                                             onEdit: engine.canEdit(page, in: collection) ? {
                                                 SharedEditRequest.shared.opening = engine.beginEdit(pageID,
                                                                                                     in: collectionID)
                                             } : nil,
                                             hasDraft: engine.draft(of: pageID) != nil))
                // Again for each new version a pull brings while it is open.
                .task(id: page.version) {
                    await engine.open(pageID, in: collectionID)
                    filesArrived += 1
                }
                .onAppear {
                    engine.read(pageID, in: collectionID)
                    #if DEBUG
                    UITestSharedPresence.readerAppeared(pageID)
                    #endif
                }
                .onDisappear { engine.read(nil, in: collectionID) }
                #if DEBUG
                .background { SharedEditingProbe() }
                #endif
                // Deleted: the page goes, and the reader with it (below).
                .sharedDeletePageAlert($deleting, in: collection)
                // Blocking its author from here hides the page: the reader goes too.
                .sheet(item: $reporting) { SharedReportSheet(subject: $0) }
        } else {
            // Gone while open (deleted, or the collection left this phone).
            Color.clear
                .screenBackground()
                .onAppear { dismiss() }
        }
    }

    static func reading(_ page: SharedPage, in collection: SharedCollection, hiding blocked: Set<String>,
                        filesArrived: Int = 0, adding: String? = nil, onDelete: (() -> Void)? = nil,
                        onReport: (() -> Void)? = nil, onEdit: (() -> Void)? = nil,
                        hasDraft: Bool = false) -> SharedReading {
        let authors = page.authorIDs.filter { !blocked.contains($0) }
        var tags: [CanvasItem.ID: String] = [:]
        for item in page.doc.memory.items {
            tags[item.id] = SharedNames.first(page.author(of: item.id), in: collection)
        }
        let together = page.mode == .together || authors.count > 1
        return SharedReading(byline: together ? madeBy(authors, in: collection) : addedBy(page, in: collection),
                             adding: adding, tags: tags, offersWhoAddedWhat: together, filesArrived: filesArrived,
                             onDelete: onDelete, onReport: onReport, onEdit: onEdit, hasDraft: hasDraft)
    }

    /// "Added by Sam, Dec 9", or "Added by you, Dec 9". The day is the
    /// page's own `createdAt`: page entries carry no time of their own.
    private static func addedBy(_ page: SharedPage, in collection: SharedCollection) -> String {
        let day = AppDateFormat.string(from: page.doc.memory.createdAt, template: "MMMd")
        if page.author == SharedCollections.me { return String(appCopy: "Added by you, \(day)") }
        let name = SharedNames.first(page.author, in: collection)
        return String(appCopy: "Added by \(name), \(day)")
    }

    /// "Made by Ann and Sam", in the app's language.
    private static func madeBy(_ authors: [String], in collection: SharedCollection) -> String {
        let names = authors.map {
            $0 == SharedCollections.me ? String(appCopy: "you") : SharedNames.first($0, in: collection)
        }
        return String(appCopy: "Made by \(SharedNames.joined(names))")
    }
}

extension View {
    /// "Delete for everyone?" (design.md 1.7), on the card and in the
    /// reader: the author's own page, the creator's page made together
    /// (ios #345), or any page for the owner.
    func sharedDeletePageAlert(_ page: Binding<SharedPage?>, in collection: SharedCollection?) -> some View {
        alert(SharedConfirmText.deleteTitle(page.wrappedValue, in: collection),
              isPresented: Binding(get: { page.wrappedValue != nil }, set: { if !$0 { page.wrappedValue = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let shown = page.wrappedValue, let collection {
                    try? SharedCollections.engine?.deletePage(shown.id, in: collection.id)
                }
            }
        } message: {
            if let shown = page.wrappedValue, let collection {
                Text(SharedConfirmText.deleting(shown, in: collection))
            }
        }
    }
}
