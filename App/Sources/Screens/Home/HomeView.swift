import MiraNoteKit
import SwiftUI

/// Home K (#354): the jar, wordmark and settings/profile chips; the
/// left-aligned hero; the latest-memory card with today's date in its
/// notch; the ask bar; the shared notices; "COLLECTIONS" with its New
/// collection pill over a grid of picture tiles; then "Recently deleted"
/// and the trigger entry. "Start a memory" floats above the bottom edge, the
/// page scrolling behind it through a fade. Forest and Sunlit Pop draw the
/// same layout in their colors and type (see `Theme`).
struct HomeView: View {
    var viewModel: HomeViewModel
    var onStart: () -> Void = {}
    /// The ask bar: opens the Mira chat.
    var onAsk: () -> Void = {}
    var onOpenCollection: (MemoryCollection) -> Void = { _ in }
    /// The latest-memory card: opens its page as the collection does.
    var onOpenPage: (LatestPage) -> Void = { _ in }
    var onOpenTrash: () -> Void = {}
    var onOpenStarJar: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onOpenProfile: () -> Void = {}
    /// The photo trigger's debug entry, at the foot of the page; nil hides it.
    var triggerEntry: TriggerDebugEntry?
    /// A page Save just made a star: it lands in the jar.
    var arrivingStar: Memory?
    /// Its page ready to fold (#206), or under Reduce Motion to fade into
    /// its star; nil if it could not be drawn: the jar only takes it in.
    var arrivingFold: StarPaper?
    /// Its fold's still of the jar's pile, drawn as the page was cut.
    var arrivingStill: SaveFold.Still?
    /// The star is in: the fold has played or a tap or leaving cut it short.
    var onStarLanded: () -> Void = {}
    /// A cover (the editor, a chat, a story) is over Home: its jar waits to
    /// bake missing dresses, so a Save's fold is not kept waiting.
    var covered = false

    @Environment(\.theme) private var theme
    @State private var addingCollection = false
    @State private var newCollectionName = ""
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// When the fold started; nil when none is playing.
    @State var foldStart: Date?
    /// The fold is the Reduce Motion fade: kept from its start.
    @State var foldFades = false
    /// Landings so far (UI tests count them).
    @State var jarBeat = 0
    /// Dresses Home has baked for its jar's stars (`dressTheJar`).
    @State var dressesBaked = 0
    /// The jar's pile as a cover opened over Home: its header jar shows it
    /// until the cover closes (`headerJar`).
    @State var coveredPile: JarPile?
    /// The latest page and the collections as a cover opened over Home:
    /// Home shows them until it closes, and while a saved page's star is
    /// still on its way into the jar, so the editor's autosaves and the
    /// saved page draw nothing on Home underneath (`held`).
    @State private var coveredShelf: Shelf?
    /// The screen's bottom inset: the home indicator's band, none on the SE.
    @State private var bottomInset: CGFloat = 0

    struct Shelf: Equatable {
        let latest: LatestPage?
        let collections: [MemoryCollection]
    }

    private var liveShelf: Shelf {
        Shelf(latest: viewModel.library.latestPage, collections: viewModel.collections)
    }

    /// A cover is over Home, or a Save's star is folding into the jar over
    /// it: Home keeps its pages as they were and draws no page picture
    /// (`HomePicture.paused`); one drawn mid-fold stalls the fold.
    private var held: Bool { covered || arrivingStar != nil }

    /// A warm grey (#8F8477), the old dateline's; Settings' chrome uses it.
    static let dateColor = Color(hex: 0x8F8477)

    /// The top of the page, to scroll back to.
    static let top = "home.top"

    var body: some View {
        let shelf = coveredShelf ?? liveShelf
        // Read here, as the old dateline did: new each time Home is drawn.
        // Body reads scenePhase (the onChange below), so a return to the
        // foreground after midnight draws it again with the new day.
        let today = HomeToday(.now)
        return ScrollViewReader { scroller in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .id(Self.top)
                        .padding(.bottom, 14)
                    hero
                        .padding(.bottom, 14)
                    if let latest = shelf.latest {
                        HomeLatestCard(latest: latest, today: today, paused: held) { onOpenPage(latest) }
                            .equatable()
                            .padding(.bottom, 16)
                    } else {
                        HomeDateTab(today: today, notched: false)
                            .padding(.leading, 1)
                            .padding(.bottom, 10)
                    }
                    promptBar
                        .anchorPreference(key: JarAnchorKey.self, value: .bounds) { .init(askBar: $0) }
                        .padding(.bottom, 16)
                    SharedRemovalNotices()
                    collectionsRow
                        .padding(.bottom, 12)
                    grid(shelf.collections)
                        .padding(.bottom, 22)

                    if !viewModel.trash.isEmpty {
                        Button {
                            onOpenTrash()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "tray")
                                    .font(.system(size: 12))
                                Text("Recently deleted (\(viewModel.trash.count))")
                                    .font(Sans.font(size: 14, weight: 600))
                            }
                            // Not drawn by the design: textSecondary (6.1:1 on
                            // the paper), not the 3.3:1 date color.
                            .foregroundStyle(theme.muted(Palette.textSecondary))
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("home.trash")
                    }

                    if let triggerEntry {
                        triggerEntry
                            .padding(.top, 28)
                    }
                }
                .padding(.horizontal, Metrics.chromeInset)
                // The chips rise 6 pt into the status-bar band: the
                // wordmark, not the chips, lines up with the editor's nav row.
                .padding(.top, -6)
                .padding(.bottom, 12)
                // The empty margin at the left edge takes a touch that starts
                // in it: SwiftUI gives a touch just outside a control to the
                // control, so a swipe from the edge (Home has nothing to go
                // back to) fired the ask bar or the left card where it ended
                // (#254). The tap does nothing.
                .overlay(alignment: .leading) {
                    Color.clear
                        .frame(width: Metrics.chromeInset)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                        .accessibilityHidden(true)
                }
            }
            // Start floats over the page's foot; the inset keeps the last
            // row and "Recently deleted" scrollable above it.
            .safeAreaInset(edge: .bottom, spacing: 0) { startButton }
            .task(id: arrivingStar?.id) { await landArrivingStar(scroller) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .task(id: dressRound) { await dressTheJar() }
        .onChange(of: held, initial: true) { coveredShelf = held ? liveShelf : nil }
        // A tap during the fold skips to the landing, and still does what
        // it tapped (the jar opens, a page starts).
        .simultaneousGesture(TapGesture().onEnded { finishFold() })
        // Over the floating Start button too.
        .overlayPreferenceValue(JarAnchorKey.self) { anchors in
            GeometryReader { proxy in
                if let foldStart, let arrivingFold, let arrivingStar, let jar = anchors.jar {
                    SaveFold(paper: arrivingFold, chip: proxy[jar], clear: anchors.askBar.map { proxy[$0].maxY } ?? 0,
                             pile: jarPile, newStar: arrivingStar.id,
                             start: foldStart, editorBackground: Theme(appearance: .system).background,
                             veilColor: theme.background, reduceMotion: foldFades, ready: arrivingStill)
                }
            }
            .ignoresSafeArea()
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active, foldStart != nil { finishFold() }
        }
        .screenBackground()
        .sharedCollectionDestinations()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.root")
        // Under a full-screen cover Home is out of reach, VoiceOver's
        // included: its words (the latest page's title) are not read
        // there or found by a query meant for the cover.
        .accessibilityHidden(covered)
        #if DEBUG
        // UI tests read the theme Home is drawn in (VoiceOver users of a
        // release build are not read it).
        .accessibilityValue(theme.appearance.rawValue)
        // Every frame Home shows, counted for UI tests (#293).
        .background { HomeShowingProbe() }
        #endif
        .alert("New collection", isPresented: $addingCollection) {
            TextField("Name", text: $newCollectionName)
            Button("Cancel", role: .cancel) { newCollectionName = "" }
            Button("Create") {
                viewModel.addCollection(title: newCollectionName)
                newCollectionName = ""
            }
        } message: {
            Text("Name your new notebook.")
        }
    }

    /// The star jar at the left, the mark and lowercase wordmark centred,
    /// the 38 pt glass settings and profile chips at the right, 8 apart.
    private var header: some View {
        HStack(alignment: .center) {
            headerJar
                .anchorPreference(key: JarAnchorKey.self, value: .center) { .init(jar: $0) }
                #if DEBUG
                // UI tests count the landings.
                .accessibilityValue("\(jarBeat)")
                #endif
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                headerCircle("home.settings", label: "Settings", action: onOpenSettings)
                headerCircle("home.profile", label: "Profile", action: onOpenProfile)
            }
        }
        .overlay {
            HStack(spacing: 5) {
                // One asset, to be swapped for a vector.
                Image("home.mark")
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 24, height: 24)
                    .foregroundStyle(theme.markTint)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                Text(verbatim: "miranote")
                    .font(theme.wordmark.font)
                    .tracking(0.12)
                    .foregroundStyle(theme.wordmark.color)
                    .lineLimit(1)
                    .accessibilityLabel(Text(verbatim: "MiraNote"))
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 2)
        }
    }

    private func headerCircle(_ icon: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(icon)
                .renderingMode(.template)
                .resizable()
                .frame(width: 20, height: 20)
                .foregroundStyle(theme.homeIcon)
                .glassCircle()
        }
        .buttonStyle(.plain)
        .circleHitTarget()
        .accessibilityLabel(label)
        .accessibilityIdentifier(icon)
    }

    /// Two lines, left aligned, at the design's line height. Each stays
    /// one line: at the largest text size "beautifully made." is wider than
    /// the narrowest phone's column, so it is set a little smaller rather
    /// than wrapping to a third line, as Start's label is.
    private var hero: some View {
        let style = theme.hero
        return VStack(alignment: .leading, spacing: style.lineSpacing) {
            Text("Your memory,")
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("beautifully made.")
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .font(style.font)
        .tracking(-0.43)
        .foregroundStyle(style.color)
        .padding(.leading, -1)
        .accessibilityElement(children: .combine)
    }

    /// The floating pill: brick red with a plus, pinned above the bottom
    /// safe area, and at least 16 pt above the screen's edge where there is
    /// none (the SE); the page fades out under it.
    private var startButton: some View {
        Button(action: onStart) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Start a memory")
                    .font(theme.homeSans(size: 17, weight: 700))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(theme.startLabel)
            .padding(.horizontal, 28)
            .frame(minWidth: 210, minHeight: 56)
            .background(
                Capsule()
                    .fill(theme.button)
                    .shadow(color: theme.startShadow.opacity(0.2), radius: 1, y: 1)
                    .shadow(color: theme.startShadow.opacity(0.32), radius: 11, y: 10)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Start a memory")
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, max(0, 16 - bottomInset))
        .background {
            LinearGradient(stops: [
                .init(color: theme.background.opacity(0), location: 0),
                .init(color: theme.background.opacity(0.94), location: 0.26),
                .init(color: theme.background, location: 0.5)
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    /// The 48 pt ask bar: the four-point star in a 36 pt rose circle, then
    /// the question. A tap anywhere on it opens the Mira chat with the
    /// chat's field focused; it never starts a note.
    private var promptBar: some View {
        HStack(spacing: 12) {
            Image("home.spark")
                .renderingMode(.template)
                .resizable()
                .frame(width: 22, height: 22)
                .foregroundStyle(theme.promptIcon)
                .frame(width: 36, height: 36)
                .background(Circle().fill(theme.promptIconFill))

            Text("When was my Paris trip?")
                .font(theme.promptFont)
                .foregroundStyle(theme.promptPlaceholder)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 48)
        .background(
            Capsule()
                .fill(theme.promptFill)
                .shadow(color: theme.homeRing.opacity(0.22), radius: 5, y: 4)
        )
        .overlay(Capsule().strokeBorder(theme.homeRing.opacity(0.18), lineWidth: 0.5))
        .contentShape(Capsule())
        // A tap, not a Button: an edge swipe across Home ended on the bar
        // as a Button and opened the chat (SwipeBackUITests).
        .onTapGesture(perform: onAsk)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ask Mira")
        // Voice Control: the words on the bar work too.
        .accessibilityInputLabels([Text("Ask Mira"), Text("When was my Paris trip?")])
        .accessibilityHint("Opens the Mira chat")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onAsk() }
        .accessibilityIdentifier("home.ask")
    }

    /// "COLLECTIONS" with the New collection pill at its right. With
    /// sharing, the pill offers a shared collection too (ios #317).
    private var collectionsRow: some View {
        HStack {
            Text("Collections")
                .textCase(.uppercase)
                .font(theme.homeSans(size: 11, weight: 700))
                .tracking(11 * 0.16)
                .foregroundStyle(theme.muted(Palette.textSecondary))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            NewCollectionTile(onNewJournal: { addingCollection = true }, card: { newCollectionPill })
        }
    }

    private var newCollectionPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            Text("New collection")
                .font(theme.homeSans(size: 13, weight: 700))
                .lineLimit(1)
        }
        .foregroundStyle(theme.ink)
        .padding(.leading, 13)
        .padding(.trailing, 16)
        .frame(minHeight: 44)
        .background(Capsule().fill(theme.newCollectionFill))
        .contentShape(Capsule())
    }

    private func grid(_ collections: [MemoryCollection]) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 15) {
            ForEach(Array(collections.enumerated()), id: \.element.id) { index, collection in
                Button {
                    onOpenCollection(collection)
                } label: {
                    HomeTile(title: collection.title, pageCount: collection.memories.count,
                             newest: collection.tilePage, style: theme.card(index), paused: held)
                        .equatable()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collection.title)
                .accessibilityValue(HomeCopy.tileMeta(pages: collection.memories.count, newest: nil))
                .accessibilityIdentifier("collection.\(collection.title)")
            }
            // Shared collections, after the journal's (ios #319).
            SharedHomeCards(after: collections.count, paused: held)
        }
    }
}

#Preview {
    HomeView(viewModel: HomeViewModel(collections: MemoryCollection.seed))
}
