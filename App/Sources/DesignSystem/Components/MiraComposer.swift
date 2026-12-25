import AVFoundation
import SwiftUI

/// A dictation take as a Mira composer shows it.
enum ComposerDictation: Equatable {
    case idle
    /// The mic is listening (or coming up) since `since`.
    case listening(since: Date)
    /// Finished: the words are on their way to the field.
    case writingDown

    /// The mic is listening, or coming up.
    var isListening: Bool {
        if case .listening = self { return true }
        return false
    }
}

/// The one way to talk to Mira (team lead, 2026-12-02, Q1A Q2A), as AI
/// assistants do it: an optional leading control ("+" in the Home chat),
/// the field, then the mic and -- once there are words -- the round ink
/// Send. A tap on the mic turns the field into a live waveform and a clock
/// with x (cancel, keep nothing) and a check (finish); finishing shows
/// "Writing it down..." with the mic and Send held, then the words land at
/// the caret for editing. Nothing is ever sent by the mic.
///
/// The surface owns the take (its recorder, its words' destination); the
/// composer stops it, through `onSystemStop`, whenever the system ends it:
/// the app leaves the foreground, a call or Siri takes the audio, or the
/// composer leaves the screen. The surface draws the background.
struct MiraComposer<Leading: View, Field: View>: View {
    /// The identifiers tests find the controls by.
    struct Names {
        var mic = "composer.mic"
        var send = "composer.send"
        var cancel = "composer.cancel"
        var finish = "composer.finish"
        var listening = "composer.listening"
        var writingDown = "composer.writingDown"
    }

    let dictation: ComposerDictation
    /// The field has words: Send shows.
    let hasWords: Bool
    /// Send acts (the surface's own rules; never while words are on their way).
    let canSend: Bool
    /// Send's work is under way: a spinner in its place.
    var sending = false
    /// The live mic's input level, 0 to 1, for the waveform; nil: it breathes.
    var level: (() -> Float)?
    /// What Send acts on, for VoiceOver, when it is not obvious.
    var sendHint: String?
    /// Why Send waits on words that are not this composer's (the writing
    /// box: the block's own take), for VoiceOver.
    var sendNote: String?
    /// Another mic's take is listening (or coming up): this one is held,
    /// dimmed, until that take is finished (the writing box, #292).
    var micHeld = false
    /// Why the mic's last take brought no words, while the surface's
    /// caption says so: VoiceOver hears it as the mic's value (#292).
    var micNote: String?
    var names = Names()
    var onMic: () -> Void
    var onCancel: () -> Void
    var onFinish: () -> Void
    var onSend: () -> Void
    var onSystemStop: () -> Void
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var field: () -> Field

    @Environment(\.scenePhase) private var scenePhase

    private var listening: Bool { dictation.isListening }

    private var writingDown: Bool { dictation == .writingDown }

    /// The mic waits: its own words are on their way, or another mic's
    /// take listens.
    private var micWaits: Bool { writingDown || micHeld }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if listening {
                cancelButton
            } else {
                leading()
            }
            // The field stays put under the take, so it keeps its words,
            // its caret and its height.
            field()
                .opacity(dictation == .idle ? 1 : 0)
                .allowsHitTesting(dictation == .idle)
                .accessibilityHidden(dictation != .idle)
                .overlay { takeOverlay }
            if listening {
                finishButton
            } else {
                micButton
                if hasWords { sendButton }
            }
        }
        .animation(.easeOut(duration: 0.15), value: dictation)
        .animation(.easeOut(duration: 0.15), value: hasWords)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { onSystemStop() }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: RunLoop.main)
        ) { note in
            // A call, Siri or an alarm takes the audio: the recorder stops
            // capturing, so the take ends (#218).
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue { onSystemStop() }
        }
        .onDisappear(perform: onSystemStop)
    }

    // MARK: The take

    @ViewBuilder private var takeOverlay: some View {
        switch dictation {
        case .idle:
            EmptyView()
        case .listening(let since):
            listeningBar(since: since)
        case .writingDown:
            Text(copy: "Writing it down...")
                .font(.miraComposer)
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .accessibilityIdentifier(names.writingDown)
        }
    }

    /// The waveform and the clock where the field was. VoiceOver reads it
    /// as one control whose activation finishes the take.
    private func listeningBar(since start: Date) -> some View {
        HStack(spacing: 10) {
            ComposerWaveform(level: level)
                .frame(maxWidth: .infinity)
            TimelineView(.periodic(from: start, by: 1)) { context in
                // The system face: Josefin has no tabular digits.
                Text(CanvasScene.timestamp(context.date.timeIntervalSince(start)))
                    .font(.system(size: TextScale.scaled(14), weight: .semibold).monospacedDigit())
                    .foregroundStyle(Palette.ink)
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Listening, double-tap to finish")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onFinish() }
        .accessibilityIdentifier(names.listening)
    }

    // MARK: Controls

    private var micButton: some View {
        Button(action: onMic) {
            Image("mira.dictation.mic")
                .renderingMode(.template)
                .resizable()
                .frame(width: 18, height: 18)
                .foregroundStyle(Palette.ink)
                .frame(width: 34, height: 34)
                .minimumHitTarget()
        }
        .buttonStyle(.plain)
        .disabled(micWaits)
        .opacity(micWaits ? 0.35 : 1)
        .accessibilityLabel("Dictate")
        .accessibilityValue(micNote ?? "")
        .accessibilityHint("Your words go into the field to edit before sending.")
        .accessibilityIdentifier(names.mic)
    }

    private var sendButton: some View {
        let enabled = canSend && !writingDown && !sending
        return Button(action: onSend) {
            ZStack {
                if sending {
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
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled || sending ? 1 : 0.35)
        .accessibilityLabel("Send")
        .accessibilityValue(writingDown ? Text("Writing it down...") : Text(sendNote ?? ""))
        .accessibilityHint(sendHint.map { Text($0) } ?? Text(""))
        .accessibilityIdentifier(names.send)
        .transition(.opacity)
    }

    private var cancelButton: some View {
        Button(action: onCancel) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Palette.ink)
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(Palette.toolSurface)
                        .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
                )
                .minimumHitTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cancel dictation")
        .accessibilityIdentifier(names.cancel)
    }

    private var finishButton: some View {
        Button(action: onFinish) {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.onInk)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Palette.action))
                .minimumHitTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Finish dictation")
        .accessibilityIdentifier(names.finish)
    }
}

extension MiraComposer where Leading == EmptyView {
    init(
        dictation: ComposerDictation, hasWords: Bool, canSend: Bool, sending: Bool = false,
        level: (() -> Float)? = nil, sendHint: String? = nil, sendNote: String? = nil, micHeld: Bool = false,
        micNote: String? = nil, names: Names = Names(),
        onMic: @escaping () -> Void, onCancel: @escaping () -> Void, onFinish: @escaping () -> Void,
        onSend: @escaping () -> Void, onSystemStop: @escaping () -> Void,
        @ViewBuilder field: @escaping () -> Field
    ) {
        self.init(
            dictation: dictation, hasWords: hasWords, canSend: canSend, sending: sending, level: level,
            sendHint: sendHint, sendNote: sendNote, micHeld: micHeld, micNote: micNote, names: names,
            onMic: onMic, onCancel: onCancel, onFinish: onFinish, onSend: onSend, onSystemStop: onSystemStop,
            leading: { EmptyView() }, field: field
        )
    }
}

/// Ink bars that move while the mic listens: with the mic's level when it
/// has one, else breathing; still under Reduce Motion.
private struct ComposerWaveform: View {
    var level: (() -> Float)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let count = 18

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let loudness = CGFloat(level?() ?? 0.6)
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Palette.ink.opacity(0.8))
                        .frame(width: 3, height: height(index, time: time, loudness: loudness))
                }
            }
            .frame(height: 26)
        }
        .accessibilityHidden(true)
    }

    private func height(_ index: Int, time: TimeInterval, loudness: CGFloat) -> CGFloat {
        let wave = sin(time * 6 + Double(index) * 0.9) * 0.5 + 0.5
        let shape = sin(Double(index) * 1.7) * 0.25 + 0.75
        return 4 + CGFloat(wave * shape) * 22 * min(1, 0.35 + loudness)
    }
}
