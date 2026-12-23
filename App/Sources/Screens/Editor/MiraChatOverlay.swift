import MiraNoteKit
import SwiftUI

/// Handoff screen 06, the Mira canvas chat: a frosted scrim over the canvas
/// and the dock, Mira's panel with the four quick actions, and the question
/// box at the bottom, riding on the keyboard: the shared Mira composer
/// (`MiraComposer`) on the writing chat box's light pill -- the mic, and
/// the round Send once there are words. The nav pills stay on top: Canvas
/// (on glass) and Done both close the chat; a draft stays in the composer.
struct MiraChatOverlay: View {
    @Binding var prompt: String
    @Binding var caret: Int?
    @Binding var focus: Bool
    let dictation: ComposerDictation
    /// Why the last take brought no words, over the box.
    let caption: String?
    let canSend: Bool
    var onUndo: () -> Void
    var undoEnabled: Bool
    var onSend: () -> Void
    var onQuickAction: (String) -> Void
    var onClose: () -> Void
    var onMic: () -> Void
    var onCancel: () -> Void
    var onFinish: () -> Void
    var onSystemStop: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            // The design's "story canvas dim glass scrim": blur 8 under
            // paper@0.38. A tap on it closes the chat.
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Palette.paper.opacity(0.38))
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                TopBar(
                    leading: "Canvas",
                    trailing: "Done",
                    onLeading: onClose,
                    onTrailing: onClose,
                    onUndo: onUndo,
                    undoEnabled: undoEnabled,
                    leadingOnGlass: true
                )
                miraPanel
                    // A tap on the panel lowers the keyboard; the quick
                    // actions still act.
                    .onTapGesture { focus = false }
                    .padding(.top, 25)
                Spacer(minLength: 0)
                questionBox
            }
        }
    }

    // MARK: Question

    /// The question box, asking Mira about the page: Return or Send sends;
    /// a paste never does. Grows to four lines, as the Home chat's does.
    private var questionBox: some View {
        MiraComposer(
            dictation: dictation,
            hasWords: !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            canSend: canSend,
            // The caption over the box: VoiceOver hears it on the mic too.
            micNote: caption,
            names: .init(mic: "mira.dictation", send: "mira.ask", cancel: "mira.dictation.cancel",
                         finish: "mira.dictation.finish", listening: "mira.dictation.listening",
                         writingDown: "mira.dictation.writingDown"),
            onMic: onMic,
            onCancel: onCancel,
            onFinish: onFinish,
            onSend: onSend,
            onSystemStop: onSystemStop
        ) {
            ChatTextView(
                text: $prompt,
                isFocused: $focus,
                font: Sans.uiFont(size: 17, weight: 500),
                caret: $caret,
                identifier: "mira.input",
                label: String(appCopy: "Ask Mira anything"),
                // The canvas's dark keyboard, as the writing's.
                keyboardAppearance: .dark,
                onSend: { if canSend { onSend() } }
            )
            .frame(maxWidth: .infinity, minHeight: ChatTextView.minHeight, alignment: .leading)
            .overlay(alignment: .leading) {
                if prompt.isEmpty {
                    Text(copy: "Ask Mira anything")
                        .font(.miraComposer)
                        .foregroundStyle(Palette.muted)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.leading, 17)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .background(GlassCapsule())
        .accessibilityAction(.escape, onClose)
        .padding(.horizontal, Metrics.chromeInset)
        // As the writing box's caption: over the box, taking no room.
        .overlay(alignment: .top) {
            if let caption {
                Text(caption)
                    .font(.miraCaption)
                    .foregroundStyle(Palette.textSecondary)
                    // A kept take's caption (#311) takes three lines at
                    // the largest text size, or for the rate limit's
                    // reason at any; four leaves one to spare.
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Metrics.chromeInset)
                    .padding(.bottom, 6)
                    .frame(height: 0, alignment: .bottom)
                    .transition(.opacity)
                    .accessibilityIdentifier("mira.caption")
            }
        }
        .animation(.easeOut(duration: 0.15), value: caption)
        // 8 above the keyboard, or the home indicator when it is down.
        .padding(.bottom, 8)
    }

    // MARK: Mira's panel

    private var miraPanel: some View {
        HStack(alignment: .top, spacing: 2) {
            MiraMark()
                .padding(.top, 24)
            VStack(alignment: .leading, spacing: 0) {
                Text("Mira can edit this canvas directly.")
                    .font(Sans.font(size: 16, weight: 700))
                    .foregroundStyle(Palette.ink)
                    // Wraps rather than truncates on a narrow phone.
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 18)
                    .padding(.top, 17)
                // One literal, so it is looked up in the string catalog.
                // swiftlint:disable:next line_length
                Text("The current page stays attached, so Mira can change color, layout, copy, stickers, or image treatment without starting over.")
                    .font(Sans.font(size: 13, weight: 700))
                    .foregroundStyle(Self.warmGrey)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    // The handoff's lh15 on 11 pt: 2 pt each side (the text is 13 pt now).
                    .padding(.vertical, 2)
                    .padding(.top, 12)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 11), GridItem(.flexible())], spacing: 8) {
                    ForEach(Array(MiraCanvasCoordinator.quickActions.enumerated()), id: \.offset) { index, action in
                        quickAction(action, primary: index == 0, solid: index == 3)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 17)
            .background(
                GlassSurface(
                    shape: RoundedRectangle(cornerRadius: 26),
                    tint: Color.white.opacity(0.48),
                    rim: Color.white.opacity(0.38),
                    highlight: false,
                    shadowOpacity: 0.1,
                    shadowRadius: 8,
                    shadowY: 12
                )
            )
        }
        .padding(.leading, 24)
        .padding(.trailing, Metrics.chromeInset)
    }

    private func quickAction(_ action: String, primary: Bool, solid: Bool) -> some View {
        Button {
            onQuickAction(action)
        } label: {
            Text(copy: action)
                .font(Sans.font(size: 12, weight: 700))
                .foregroundStyle(primary ? Color.white : Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    Capsule()
                        .fill(primary ? Palette.ink : (solid ? Color(hex: 0xF7F6F3) : Color.white.opacity(0.58)))
                        .overlay(Capsule().strokeBorder(
                            primary ? Color(hex: 0x6C6C6C).opacity(0.42) : Color(hex: 0x929292).opacity(0.72),
                            lineWidth: 1
                        ))
                )
                .minimumHitTarget()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mira.action.\(action)")
    }

    /// The handoff's warm grey for the panel's body line.
    private static let warmGrey = Color(hex: 0x8F7E76)
}
