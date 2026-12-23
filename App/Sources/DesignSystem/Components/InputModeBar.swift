import SwiftUI

/// The bottom tool bar (2026-10-07 handoff): one 40 pt icon capsule per tool,
/// sharing the row evenly. Inactive tools sit on the tool surface with a
/// hairline; the active one fills with the selected-tool green. Names live in
/// the accessibility label, not on screen.
struct InputModeBar: View {
    var active: EditorMode?
    /// Layout (#183) arranges what is on the page: dimmed when it has
    /// nothing to arrange or must wait.
    var layoutEnabled = true
    /// Why Layout is dimmed, for VoiceOver.
    var layoutHint: String?
    /// A tap on the dimmed Layout: the scene says why.
    var onDimmedLayout: () -> Void = {}
    var onSelect: (EditorMode) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(EditorMode.allCases) { mode in
                Button {
                    onSelect(mode)
                } label: {
                    item(mode)
                }
                .buttonStyle(.plain)
                .disabled(mode == .layout && !layoutEnabled)
                .opacity(mode == .layout && !layoutEnabled ? 0.4 : 1)
                .accessibilityLabel(mode.title)
                .accessibilityHint(mode == .layout && !layoutEnabled ? layoutHint ?? "" : "")
                .accessibilityIdentifier("mode.\(mode.rawValue)")
                .accessibilityAddTraits(mode == active ? .isSelected : [])
                // Outside `disabled`: the dimmed button still answers a tap.
                .overlay {
                    if mode == .layout && !layoutEnabled {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(perform: onDimmedLayout)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(.horizontal, Metrics.toolBarInset)
        // One element for the bar's frame (a sheet above must clear it); the
        // tools inside keep their own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mode.bar")
    }

    private func item(_ mode: EditorMode) -> some View {
        ToolCapsule(isActive: mode == active) {
            Image(mode.iconAsset)
                .renderingMode(.template)
                .resizable()
                .frame(width: 20, height: 20)
        }
    }
}

/// One icon-only capsule of the tool bar, 40 tall, sharing the row's width
/// with its neighbors. Background's second level is drawn in it too (P1A).
struct ToolCapsule<Icon: View>: View {
    var isActive = false
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        icon()
            .foregroundStyle(isActive ? Palette.onInk : Palette.toolIcon)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                Capsule()
                    .fill(isActive ? Palette.selectedTool : Palette.toolSurface)
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: isActive ? 0 : 1))
                    // The handoff lifts the active tile: 0 12 12 ink@0.10.
                    .shadow(color: Palette.ink.opacity(isActive ? 0.10 : 0), radius: 6, y: 12)
            )
            .minimumHitTarget()
    }
}

/// Bottom hint + primary action ("Go") shared by most editor scenes.
struct ActionRow: View {
    let hint: String
    var actionTitle: String = "Go"
    var onGo: () -> Void = {}

    var body: some View {
        HStack {
            Text(hint)
                .font(.miraCaption)
                .foregroundStyle(Palette.textSecondary)
            Spacer()
            Button(actionTitle, action: onGo)
                .buttonStyle(PrimaryPill(horizontalPadding: 20, verticalPadding: 9))
        }
        .padding(.horizontal, Metrics.screenPadding)
    }
}
