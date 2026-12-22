import SwiftUI

/// Editor top bar (2026-10-07 handoff): a frosted leading pill | center title,
/// or the undo glyph when the scene has no title (the canvas) | an ink
/// trailing pill. Both pills draw at the design's 34 pt (70 and 60 wide) and
/// hit-test at 44. The center stays optically centered regardless of the
/// side widths.
struct TopBar: View {
    var leading: String?
    var leadingSymbol: String?
    var title: String = ""
    var trailing: String? = "Done"
    var onLeading: () -> Void = {}
    var onTrailing: () -> Void = {}
    /// When set and `title` is empty, a centered undo icon replaces the title.
    var onUndo: (() -> Void)?
    /// Dims and disables the undo icon when there is nothing to undo.
    var undoEnabled = true
    /// Dims and disables the leading pill (Home while writing).
    var leadingEnabled = true
    /// Dims and disables the trailing pill (Add while picks import, Save
    /// while writing).
    var trailingEnabled = true
    /// The leading pill over the Mira chat's frosted scrim (screen 06):
    /// white@0.54 with a white rim and an ink label.
    var leadingOnGlass = false
    /// The action fill; the accent while a Mira result waits (screen 07).
    var trailingFill = Palette.action

    var body: some View {
        ZStack {
            if !title.isEmpty {
                Text(copy: title)
                    .font(.miraScreenTitle)
                    .foregroundStyle(Palette.ink)
            } else if let onUndo {
                Button(action: onUndo) {
                    // The handoff's own thin u-turn glyph, 18 pt.
                    Image("nav.undo")
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: 18, height: 18)
                        .foregroundStyle(Palette.ink)
                        // 34 tall like the pills, hit-testing at 44: a 44 pt
                        // frame made the canvas header 10 pt taller than the
                        // panels', and content jumped on every switch.
                        .frame(width: 44, height: 34)
                        .minimumHitTarget()
                }
                .buttonStyle(.plain)
                .disabled(!undoEnabled)
                .opacity(undoEnabled ? 1 : 0.35)
                .accessibilityLabel("Undo")
                .accessibilityIdentifier("editor.undo")
            }

            HStack {
                if let leading {
                    Button(action: onLeading) {
                        HStack(spacing: 5) {
                            if let leadingSymbol {
                                Image(systemName: leadingSymbol)
                                    .font(.system(size: 10, weight: .semibold))
                                    .accessibilityHidden(true)
                            }
                            Text(copy: leading)
                        }
                    }
                    .buttonStyle(NavPill(
                        prominent: false, muted: !leadingOnGlass,
                        surface: leadingOnGlass ? .scrim : .paper, width: NavPill.leadingWidth
                    ))
                    .disabled(!leadingEnabled)
                    .opacity(leadingEnabled ? 1 : 0.35)
                    // Tool pages repeat the pill's word in the composer
                    // (Add, Done); tests reach the header by position.
                    .accessibilityIdentifier("nav.leading")
                }

                Spacer()

                if let trailing {
                    Button(action: onTrailing) { Text(copy: trailing) }
                        .buttonStyle(NavPill(prominent: true, fill: trailingFill, width: NavPill.trailingWidth))
                        .disabled(!trailingEnabled)
                        .opacity(trailingEnabled ? 1 : 0.35)
                        .accessibilityIdentifier("nav.trailing")
                }
            }
        }
        .padding(.horizontal, Metrics.chromeInset)
        .padding(.top, 2)
        .padding(.bottom, Metrics.navToCanvas)
    }
}

/// The handoff's 34 pt navigation pill: frosted white for the way back, ink
/// (or forest) for the way forward. Josefin SemiBold 12. The way-back label
/// is muted #878476 on editor scenes and ink on the Mira chat.
struct NavPill: ButtonStyle {
    static let leadingWidth: CGFloat = 70
    static let trailingWidth: CGFloat = 60

    /// What the way-back pill's frost sits on.
    enum Surface {
        /// The editor's paper: white@0.72 with an ink@0.07 rim.
        case paper
        /// The Mira chat (screen 02): white@0.62 with a white@0.40 rim.
        case chat
        /// The Mira canvas chat's glass scrim (06): white@0.54, white@0.35 rim.
        case scrim
    }

    var prominent: Bool
    var muted = false
    var surface = Surface.paper
    /// The prominent pill's fill.
    var fill = Palette.action
    /// The design's fixed pill width; nil sizes the pill to its label.
    var width: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.miraNav)
            .lineLimit(1)
            .foregroundStyle(prominent ? Palette.onInk : (muted ? Palette.muted : Palette.ink))
            .padding(.horizontal, width == nil ? 16 : 0)
            .frame(width: width, height: 34)
            .frame(minWidth: width == nil ? 60 : nil)
            .background(
                Capsule()
                    .fill(prominent ? fill : Color.white.opacity(frost))
                    .overlay(
                        Capsule().strokeBorder(rim, lineWidth: 1)
                    )
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .minimumHitTarget()
    }

    /// White over paper and chat: Warm Light's paper (#354) is too light for
    /// the 72% and 62% frosts of before to show.
    private var frost: Double {
        switch surface {
        case .paper: return 1
        case .chat: return 1
        case .scrim: return 0.54
        }
    }

    private var rim: Color {
        if prominent { return .clear }
        switch surface {
        case .paper: return Palette.ink.opacity(0.07)
        case .chat: return Color.white.opacity(0.40)
        case .scrim: return Color.white.opacity(0.35)
        }
    }
}
