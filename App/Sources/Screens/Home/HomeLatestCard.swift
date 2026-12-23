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

    /// Under the latest page's title: "December 20 · Daily Log".
    static func latestMeta(_ latest: LatestPage) -> String {
        "\(CaptionDate.string(for: latest.memory.memoryDate)) \u{00B7} \(latest.collection.title)"
    }

    /// Under a tile: "2 pages · Dec 20", or the count alone while empty.
    static func tileMeta(pages: Int, newest: Date?) -> String {
        let count = String(appCopy: "\(pages) pages")
        guard let newest else { return count }
        return "\(count) \u{00B7} \(AppDateFormat.string(from: newest, template: "MMMd"))"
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

/// The latest-memory card (Home K, #354): a light rose card with today's
/// date in a notch at its top left; "LATEST MEMORY", the page's title, its
/// date and collection, and a round arrow at the left; the whole page as a
/// small sheet tilted 3 degrees at the right. One button: it opens the page.
struct HomeLatestCard: View {
    let latest: LatestPage
    var onOpen: () -> Void

    @Environment(\.theme) private var theme

    static let corner: CGFloat = 22
    static let minHeight: CGFloat = 232

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: 0) {
                text
                Spacer(minLength: 12)
                Color.clear.frame(width: 150)
            }
            .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .topLeading)
            .background(alignment: .topTrailing) { sheet }
            .background(theme.latestCardFill)
            .clipShape(RoundedRectangle(cornerRadius: Self.corner))
            .overlay(alignment: .topLeading) { HomeDateTab() }
            .contentShape(RoundedRectangle(cornerRadius: Self.corner))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeCopy.latestLabel(latest))
        .accessibilityHint(Text("Opens the page"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.latest")
    }

    private var text: some View {
        let muted = theme.muted(Palette.textSecondary)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Latest memory")
                .textCase(.uppercase)
                .font(theme.homeSans(size: 10.5, weight: 700))
                .tracking(10.5 * 0.16)
                .foregroundStyle(muted)
            Text(HomeCopy.title(latest.memory))
                .font(theme.homeSerif(size: 30, weight: 600))
                .foregroundStyle(theme.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, -1)
                .padding(.top, 9)
            Text(HomeCopy.latestMeta(latest))
                .font(theme.homeSans(size: 13, weight: 600))
                .foregroundStyle(muted)
                .lineLimit(1)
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
        HomePageSheet(memory: latest.memory)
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
    var notched = true

    @Environment(\.theme) private var theme

    var body: some View {
        let label = Text(HomeCopy.today(.now))
            .font(theme.homeSans(size: 11, weight: 700))
            .tracking(11 * 0.16)
            .foregroundStyle(theme.muted(Palette.textSecondary))
            .lineLimit(1)
            .frame(minHeight: 34)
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
