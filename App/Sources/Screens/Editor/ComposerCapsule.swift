import SwiftUI

/// The handoff's 54 pt glass composer: its leading content from x 17 and an
/// ink 52x34 action pill (Apply, Add; Generate is 74) at x 271 of 342 --
/// 19 from the trailing edge, vertically centered. The canvas, the
/// Background tool and every tool page (screens 23-36) use this one.
/// Asking Mira, the action is the round ink Send (arrow up) of every Mira
/// composer, not a "Go" pill (team lead, 2026-12-02).
struct ComposerCapsule<Leading: View>: View {
    /// The pill's words; nil draws the round Send.
    let action: String?
    let actionID: String
    let canAct: Bool
    /// The round Send's work is under way: a spinner in its place.
    var working = false
    var actionWidth: CGFloat = 52
    /// Why the pill waits (the canvas's Send: a take from the Mira chat still
    /// being written down), or what its work is doing (the sticker panel's
    /// "Working..."): VoiceOver hears it, and a waiting pill dims meanwhile.
    var actionNote: String?
    let onAct: () -> Void
    @ViewBuilder var leading: () -> Leading

    var body: some View {
        HStack(spacing: 8) {
            leading()
            Button(action: onAct) {
                if let action {
                    Text(copy: action)
                        .font(.miraComposerAction)
                        .foregroundStyle(Palette.onInk)
                        // A margin inside the pill for the 16 pt label.
                        .padding(.horizontal, 14)
                        .frame(minWidth: actionWidth)
                        .frame(height: 34)
                        .background(Capsule().fill(Palette.action))
                        .minimumHitTarget()
                } else {
                    ZStack {
                        if working {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Palette.onInk)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(Palette.onInk)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Palette.action))
                    .minimumHitTarget()
                }
            }
            // The handoff draws the pill in full ink at rest: it stays
            // disabled with nothing to send, but is not greyed out.
            .buttonStyle(ComposerActionStyle())
            .disabled(!canAct)
            // A pill waiting on its words dims as the chat's Send does: they
            // are typed, so a full-ink pill that does nothing on a tap
            // would look broken. The empty pill keeps its ink -- the empty
            // composer already says there is nothing to send -- and so does
            // the spinner, which shows the work itself.
            .opacity(actionNote == nil || working ? 1 : 0.6)
            .accessibilityValue(actionNote ?? "")
            .accessibilityLabel(action.map { Text(copy: $0) } ?? Text("Send"))
            .accessibilityIdentifier(actionID)
        }
        .padding(.leading, 17)
        .padding(.trailing, 19)
        .frame(height: 54)
        .background(GlassCapsule())
        .padding(.horizontal, Metrics.chromeInset)
    }
}

/// The composer while the Background tool is open (screen 05): words that
/// describe a backdrop, and Apply asks Mira to paint it for this page; with
/// no words Apply returns to the canvas (Q6A). While the painting is on its
/// way it is Mira's working bar, "Painting..." with Stop (R5A).
struct BackgroundApplyBar: View {
    @Binding var words: String
    var focus: FocusState<Bool>.Binding
    var painting: Bool
    /// The trimmed words, "" when none were typed.
    var onApply: (String) -> Void
    var onStop: () -> Void
    /// When Apply started: Stop sits on the same spot, so a double tap must
    /// not stop the painting it just started.
    @State private var appliedAt = Date.distantPast

    var body: some View {
        if painting {
            MiraWorkingBar(verb: String(appCopy: "Painting..."), stopID: "background.apply", onStop: stop,
                           verbID: "background.status")
        } else {
            ComposerCapsule(action: "Apply", actionID: "background.apply", canAct: true, onAct: apply) {
                TextField("", text: $words, prompt: Text("Apply to this page").foregroundStyle(Palette.muted))
                    .font(.miraComposer)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.forest)
                    .submitLabel(.go)
                    .focused(focus)
                    .onSubmit(apply)
                    .accessibilityLabel("Describe a background for this page")
                    .accessibilityIdentifier("background.apply.input")
            }
        }
    }

    private func apply() {
        let sent = words.trimmingCharacters(in: .whitespacesAndNewlines)
        words = ""
        focus.wrappedValue = false
        appliedAt = Date()
        onApply(sent)
    }

    private func stop() {
        guard Date().timeIntervalSince(appliedAt) > 0.5 else { return }
        onStop()
    }
}

/// The composer's action pill as drawn: no disabled dimming, a light press.
private struct ComposerActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.82 : 1)
    }
}
