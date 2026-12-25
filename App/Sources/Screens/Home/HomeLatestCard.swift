import MiraNoteKit
import SwiftUI

/// Home's dates and counts, in the app's language (Home K, #354).
enum HomeCopy {
    /// Today in the latest card's notch: "TUESDAY / DECEMBER 22".
    static func today(_ date: Date) -> String {
        let weekday = AppDateFormat.string(from: date, template: "EEEE")
        let day = AppDateFormat.string(from: date, template: "MMMMd")
        return "\(weekday)  /  \(day)".uppercased()
    }

    /// Today as VoiceOver reads it: "Tuesday December 22".
    static func todaySpoken(_ date: Date) -> String {
        "\(AppDateFormat.string(from: date, template: "EEEE")) \(AppDateFormat.string(from: date, template: "MMMMd"))"
    }

    /// Under the latest page's title: "December 20 · Daily Log".
    static func latestMeta(_ latest: LatestPage) -> String {
        "\(CaptionDate.string(for: latest.memory.memoryDate)) \u{00B7} \(latest.collection.title)"
    }

    /// Under a tile: "2 pages · Dec 20"; the count alone without a date;
    /// "No pages here yet." while empty.
    static func tileMeta(pages: Int, newest: Date?) -> String {
        guard pages > 0 else { return String(appCopy: "No pages here yet.") }
        let count = String(appCopy: "\(pages) pages")
        guard let newest else { return count }
        return "\(count) \u{00B7} \(AppDateFormat.string(from: newest, template: "MMMd"))"
    }

    /// The size a title is set at so its widest word fits `width` whole
    /// (SwiftUI breaks a word wider than its line mid-word), never below
    /// 70% of `font`'s. Chinese breaks between any two characters.
    static func fittedSize(_ text: String, font: UIFont, width: CGFloat) -> CGFloat {
        let widest = text.split(whereSeparator: \.isWhitespace)
            .flatMap { word in
                word.contains { $0.unicodeScalars.first.map { $0.value >= 0x3000 } ?? false }
                    ? word.map { String($0) } : [String(word)]
            }
            .map { $0.size(withAttributes: [.font: font]).width }
            .max() ?? 0
        guard width > 0, widest > width else { return font.pointSize }
        return font.pointSize * max(0.7, width / widest)
    }

    /// The page's title, or the app's fallback for an untitled one.
    static func title(_ memory: Memory) -> String {
        let title = memory.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? String(appCopy: "Untitled") : title
    }

    /// What VoiceOver reads for the latest card.
    static func latestLabel(_ latest: LatestPage) -> String {
        [String(appCopy: "Latest memory"), title(latest.memory),
         CaptionDate.string(for: latest.memory.memoryDate), latest.collection.title].joined(separator: ", ")
    }
}

/// Today's date as Home shows and VoiceOver reads it, worked out where
/// Home's body reads the clock, so it is new each time Home is drawn.
struct HomeToday: Equatable {
    let shown: String
    let spoken: String

    init(_ date: Date) {
        shown = HomeCopy.today(date)
        spoken = HomeCopy.todaySpoken(date)
    }
}

/// The latest-memory card (Home K, #354): a light rose card with today's
/// date in a notch at its top left; "LATEST MEMORY", the page's title, its
/// date and collection, and a round arrow at the left; the whole page as a
/// small sheet tilted 3 degrees at the right. One button: it opens the page.
/// The date in the notch is drawn over it, its own element for VoiceOver,
/// and takes no touches. Drawn again only when what it shows changes.
struct HomeLatestCard: View, Equatable {
    let latest: LatestPage
    /// Today: Home's body reads the clock.
    let today: HomeToday
    /// A cover is over Home: the sheet draws nothing new (`HomePicture`).
    let paused: Bool
    var onOpen: () -> Void

    @Environment(\.theme) private var theme

    static let corner: CGFloat = 22
    static let minHeight: CGFloat = 232

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: 0) {
                text
                Spacer(minLength: 12)
                // The sheet's room: its 150, its 26 off the edge and the
                // 11 its tilt swings its foot in, so large text stays clear.
                Color.clear.frame(width: 150 + 26 + 11)
            }
            .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .topLeading)
            .background(alignment: .topTrailing) { sheet }
            .background(theme.latestCardFill)
            .clipShape(RoundedRectangle(cornerRadius: Self.corner))
            .contentShape(RoundedRectangle(cornerRadius: Self.corner))
        }
        .buttonStyle(.plain)
        // On the Button itself: a new element around it left the Button
        // under it as a second control on the same frame.
        .accessibilityLabel(HomeCopy.latestLabel(latest))
        .accessibilityHint(Text("Opens the page"))
        .accessibilityIdentifier("home.latest")
        .overlay(alignment: .topLeading) {
            HomeDateTab(today: today)
                .allowsHitTesting(false)
        }
    }

    static func == (lhs: HomeLatestCard, rhs: HomeLatestCard) -> Bool {
        lhs.latest == rhs.latest && lhs.today == rhs.today && lhs.paused == rhs.paused
    }

    private var text: some View {
        let muted = theme.muted(Palette.textSecondary)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Latest memory")
                .textCase(.uppercase)
                .font(theme.homeSans(size: 10.5, weight: 700))
                .tracking(10.5 * 0.16)
                .foregroundStyle(muted)
            // A third line only above the default text size: the card keeps
            // its height at the default.
            HomeTitle(text: HomeCopy.title(latest.memory), size: 30, lines: TextScale.current > 1 ? 3 : 2)
                .padding(.leading, -1)
                .padding(.top, 9)
            Text(HomeCopy.latestMeta(latest))
                .font(theme.homeSans(size: 13, weight: 600))
                .foregroundStyle(muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 6)
            Spacer(minLength: 16)
            Image(systemName: "arrow.right")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(theme.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(theme.promptFill))
                .overlay(Circle().strokeBorder(theme.homeRing.opacity(0.2), lineWidth: 0.5))
                .padding(.leading, -4)
        }
        .padding(.leading, 18)
        .padding(.top, 63)
        .padding(.bottom, 14)
    }

    /// The whole page, 150 wide, tilted about its top centre; the card's
    /// bottom edge cuts it.
    private var sheet: some View {
        HomePicture(memory: latest.memory, paused: paused)
            .equatable()
            .frame(width: 150, height: 214)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(theme.homeRing.opacity(0.22), lineWidth: 0.5)
            )
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Palette.cardFill)
                    .shadow(color: theme.homeShadow.opacity(0.3), radius: 10, y: 12)
            )
            .rotationEffect(.degrees(3), anchor: .top)
            .padding(.top, 34)
            .padding(.trailing, 26)
    }
}

/// Today's date in small caps. On the latest card it sits in a notch of
/// the screen's background, with rounded inner corners; alone (no pages
/// yet) it is the same line without the notch.
struct HomeDateTab: View {
    let today: HomeToday
    var notched = true

    @Environment(\.theme) private var theme

    var body: some View {
        let label = Text(today.shown)
            .font(theme.homeSans(size: 11, weight: 700))
            .tracking(11 * 0.16)
            .foregroundStyle(theme.muted(Palette.textSecondary))
            .lineLimit(1)
            .frame(minHeight: 34)
            .accessibilityLabel(today.spoken)
            .accessibilityIdentifier("home.today")
        if notched {
            label
                .padding(.leading, 1)
                .padding(.trailing, 16)
                .background(UnevenRoundedRectangle(bottomTrailingRadius: 16).fill(theme.background))
                .overlay(alignment: .topTrailing) { InverseCorner().offset(x: 16) }
                .overlay(alignment: .bottomLeading) { InverseCorner().offset(y: 16) }
        } else {
            label
        }
    }
}

/// A 16 pt square of the screen's background less a quarter circle at its
/// bottom right: the notch's outside corners flare into the card.
private struct InverseCorner: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Shape16()
            .fill(theme.background)
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }

    private struct Shape16: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                        tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: rect.width)
            path.closeSubpath()
            return path
        }
    }
}
