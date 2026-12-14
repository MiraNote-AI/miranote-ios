import MiraNoteKit
import SwiftUI

/// What the reader adds for a shared page (design.md 1.5): the "Added
/// by" or "Made by" line, and each element's author for "Who added what".
struct SharedReading {
    var byline: String
    /// Element id to its author's first name.
    var tags: [CanvasItem.ID: String]
    /// The toggle shows where more than one person added to the page.
    var offersWhoAddedWhat: Bool
    /// Bumped when the page's files have come down: the page redraws.
    var filesArrived = 0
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

/// A shared page in the reader (ios #319): the page as drawn (a blocked
/// person's elements left out), marked seen, its files fetched now on any
/// network (`open`). Not editable here yet; a together page is read like
/// any page (no 10 s refresh and no "Sam is adding" before #239).
struct SharedReadingView: View {
    let collectionID: UUID
    let pageID: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var filesArrived = 0

    var body: some View {
        let blocked = SharedCollections.blockedUserIDs
        if let engine = SharedCollections.engine, let collection = engine.library.collection(collectionID),
           let page = collection.visiblePages(hiding: blocked).first(where: { $0.id == pageID }) {
            ReadingView(memory: page.memory(hiding: blocked), onBack: { dismiss() },
                        photoSaver: HomeFlow.makePhotoSaver(),
                        shared: Self.reading(page, in: collection, hiding: blocked, filesArrived: filesArrived))
                .task(id: pageID) {
                    await engine.open(pageID, in: collectionID)
                    filesArrived += 1
                }
        } else {
            // Gone while open (deleted, or the collection left this phone).
            Color.clear
                .screenBackground()
                .onAppear { dismiss() }
        }
    }

    static func reading(_ page: SharedPage, in collection: SharedCollection,
                        hiding blocked: Set<String>, filesArrived: Int = 0) -> SharedReading {
        let authors = page.authorIDs.filter { !blocked.contains($0) }
        var tags: [CanvasItem.ID: String] = [:]
        for item in page.doc.memory.items {
            tags[item.id] = SharedNames.first(page.author(of: item.id), in: collection)
        }
        let together = page.mode == .together || authors.count > 1
        return SharedReading(byline: together ? madeBy(authors, in: collection) : addedBy(page, in: collection),
                             tags: tags, offersWhoAddedWhat: together, filesArrived: filesArrived)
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
        let list = ListFormatter()
        list.locale = AppSettings.shared.language.locale
        let joined = list.string(from: names) ?? names.joined(separator: ", ")
        return String(appCopy: "Made by \(joined)")
    }
}
