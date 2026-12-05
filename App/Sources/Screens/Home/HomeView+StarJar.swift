import MiraNoteKit
import SwiftUI

// MARK: - The star jar

/// Home's star jar: its circle in the header, the stars it shows and a
/// saved page's star landing in it (#206). The circle and the fold over
/// Home share HomeView's fold state, so that state is internal.
extension HomeView {
    /// This month's stars, as the jar shows them, each in its page's dress
    /// once it is baked.
    var jarPile: JarPile {
        // Read here so that each dress Home bakes redraws the jar with it.
        _ = dressesBaked
        return Self.jarPile(in: viewModel.library)
    }

    /// This month's stars in `library`, laid out as Home's jar shows them.
    static func jarPile(in library: MemoryLibrary) -> JarPile {
        JarPile(StarJar.stars(in: library, during: JarPeriod.month.interval(containing: .now)).map(\.id))
    }

    private var jarStars: [JarStar] {
        StarJar.stars(in: viewModel.library, during: JarPeriod.month.interval(containing: .now))
    }

    /// When Home looks for dresses its jar is missing: for this month's
    /// jar, again once a star has landed, and once a cover over Home has
    /// closed (nothing is baked under one). A star on its way keeps the
    /// dress its fold cut (`StarFace.keep` as it lands), so Home bakes
    /// nothing meanwhile.
    struct DressRound: Equatable {
        let month: Date
        let arriving: Memory.ID?
        let covered: Bool
    }

    var dressRound: DressRound {
        DressRound(month: JarPeriod.month.interval(containing: .now).start, arriving: arrivingStar?.id,
                   covered: covered)
    }

    /// Bakes the dresses this month's stars are missing -- pages saved
    /// before design X's dresses (#234), or whose dress iOS cleared from
    /// Caches -- as the jar screen's stars do: `StarFace.bakeInTurn`, one
    /// at a time a frame apart, into the same cache. The header jar shows
    /// each one as it is baked, with no visit to the jar screen (#243).
    /// Not under a cover: each bake renders a page on the main actor, and a
    /// crowded jar's bakes kept a Save's fold waiting about a second.
    func dressTheJar() async {
        guard arrivingStar == nil, !covered else { return }
        for star in jarStars where StarFace.cached(star.id) == nil {
            if Task.isCancelled { return }
            if await StarFace.bakeInTurn(star.memory) != nil { dressesBaked += 1 }
        }
    }

    /// The star jar's circle: the glass jar, small, with this month's
    /// stars (design X). While a Save folds, the fold draws it.
    var headerJar: some View {
        Button(action: onOpenStarJar) {
            HeaderJar(pile: coveredPile ?? jarPile, covered: covered)
                .equatable()
                .frame(width: 30, height: 30)
                .opacity(foldStart == nil ? 1 : 0)
                .glassCircle()
        }
        .buttonStyle(.plain)
        .circleHitTarget()
        // The count in the label: DEBUG builds keep the value for the
        // landings UI tests count.
        .accessibilityLabel(Text("Star jar, \(jarStars.count) stars"))
        .accessibilityIdentifier("home.starJar")
        .onChange(of: covered, initial: true) { coveredPile = covered ? jarPile : nil }
    }

    /// The page folds into its star over Home and drops into the jar
    /// (`SaveFold`, 1.8 s); under Reduce Motion it cross-fades to its star,
    /// which fades out where it is as it fades into the jar (0.5 s).
    /// Haptics on the fold's beats. Home scrolls to its top at once, under
    /// the fold: the jar chip scrolls with the page.
    func landArrivingStar(_ scroller: ScrollViewProxy) async {
        guard arrivingStar != nil else { return }
        scroller.scrollTo(Self.top, anchor: .top)
        do {
            if arrivingFold != nil {
                let start = Date.now
                let fades = ReduceMotion.resolved(reduceMotion)
                let haptics = fades ? StarFold.fadeHaptics : StarFold.haptics
                let land = fades ? StarFold.fadeEnd : StarFold.land, end = fades ? StarFold.fadeEnd : StarFold.end
                let generators = StarHaptics()
                foldFades = fades
                foldStart = start
                // A tap may finish the fold before this task is cancelled.
                func wait(until ms: Double) async throws {
                    try await sleep(until: ms, from: start)
                    if foldStart != start { throw CancellationError() }
                }
                var landedYet = false
                for haptic in haptics {
                    if !landedYet, haptic.ms >= land {
                        try await wait(until: land)
                        landedYet = true
                        landed()
                    }
                    try await wait(until: haptic.ms)
                    generators.play(haptic)
                }
                if !landedYet {
                    try await wait(until: land)
                    landed()
                }
                try await wait(until: end)
                foldStart = nil
            } else {
                try await Task.sleep(for: .milliseconds(450))
                landed()
                try await Task.sleep(for: .milliseconds(800))
            }
        } catch {
            // Cut short: by a tap or the app leaving (`finishFold` has
            // run), or by Home leaving with no tap on it mid-fold (a
            // VoiceOver activation opens the jar), which cancels this
            // task. Then the star is in at once, as when the app leaves,
            // and the fold does not play again when Home is back.
            finishFold()
            return
        }
        onStarLanded()
    }

    /// The jar takes the star in; VoiceOver, which sees none of the fold,
    /// hears it. A star dated another month went into that month's jar,
    /// not the header's, and faded at its mouth: Home's save toast names
    /// the month once the fold is over, and VoiceOver hears the toast
    /// instead (#259).
    private func landed() {
        jarBeat += 1
        if let date = arrivingStar?.memoryDate, StarJar.otherMonth(for: date, now: .now) != nil { return }
        let words = String(appCopy: "Saved to your star jar")
        AccessibilityNotification.Announcement(words).post()
        #if DEBUG
        UITestAnnouncement.said(words)
        #endif
    }

    private func sleep(until ms: Double, from start: Date) async throws {
        try await StarClock.sleep(until: ms, from: start)
    }

    /// A tap, or the app leaving the front, during the fold: the star is
    /// in the jar at once.
    func finishFold() {
        guard let start = foldStart else { return }
        let land = foldFades ? StarFold.fadeEnd : StarFold.land
        if StarClock.ms(since: start) < land { landed() }
        foldStart = nil
        onStarLanded()
    }
}

/// Home's header jar: the same glass jar, small, with this month's stars.
/// Drawn again only when its pile looks different, and Home keeps its pile
/// while a cover hides it (`coveredPile`): a pile of 300 stars took the
/// main thread about a quarter of a second to draw (simulator), and Home
/// redrew it on every change of its own -- under the editor, before a
/// Save's fold could start.
struct HeaderJar: View, Equatable {
    let pile: JarPile
    /// A cover is over Home (UI tests count the drawings under one).
    var covered = false
    /// Points per jar unit: about 19 x 26 pt in its 38 pt circle.
    static let unit: CGFloat = 0.15
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { [glass = theme.jarGlass] context, size in
            let s = Self.unit // swiftlint:disable:this identifier_name
            var ctx = context
            ctx.translateBy(x: size.width / 2, y: size.height / 2 + 78 * s)
            ctx.scaleBy(x: s, y: s)
            JarArt.back(in: ctx, s: s, glass: glass)
            #if DEBUG
            StarJarProbe.header(pile, covered: covered)
            #endif
            pile.draw(in: ctx)
            JarArt.front(in: ctx, s: s, glass: glass)
            JarArt.cap(in: ctx, s: s)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func == (lhs: HeaderJar, rhs: HeaderJar) -> Bool {
        lhs.pile == rhs.pile
    }
}
