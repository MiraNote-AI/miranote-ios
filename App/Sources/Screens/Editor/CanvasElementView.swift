import AVFoundation
import MiraNoteKit
import SwiftUI

/// Renders one canvas element by content type.
struct CanvasElementView: View {
    let item: CanvasItem
    let isSelected: Bool
    let isEditingText: Bool
    let isPlaying: Bool
    var imageStore = ImageFileStore()
    var text: Binding<String>
    var textFocus: FocusState<CanvasItem.ID?>.Binding
    var onTogglePlay: () -> Void
    var onEditNote: () -> Void
    /// On a light page, the "tap to play" pill's darker rim
    /// (`PageChromeRim`).
    @Environment(\.overPageRim) private var pageRim

    var body: some View {
        switch item.content {
        case .text(let block):
            textView(block)
        case .image(let ref):
            imageView(ref)
                .accessibilityLabel(Text("Photo"))
                .accessibilityIdentifier("element.image")
        case .sticker(let sticker):
            stickerView(sticker)
                .accessibilityIdentifier("element.sticker")
        case .sound(let clip):
            soundView(clip)
        }
    }

    /// Real pixels when the ref has a file (with its filter and frame
    /// treatments); the warm gradient placeholder otherwise.
    @ViewBuilder private func imageView(_ ref: ImageRef) -> some View {
        if let image = CanvasImageCache.image(
            fileName: ref.fileName,
            filterName: ref.filterName,
            store: imageStore,
            maxPixels: CanvasImageCache.displayPixels
        ) {
            // Fill THEN pin to the element box and clip: without the
            // explicit frame, scaledToFill inflates layout to the
            // photo's long side and paints over neighbors.
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: item.size.width, height: item.size.height)
                .clipped()
                .photoFrame(ref.frameName)
        } else {
            GradientPlaceholder(tint: Self.tint(for: ref), onPage: true)
        }
    }

    @ViewBuilder private func stickerView(_ sticker: GeneratedSticker) -> some View {
        if let image = CanvasImageCache.image(
            fileName: sticker.fileName,
            filterName: "",
            store: imageStore,
            maxPixels: CanvasImageCache.displayPixels
        ) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        } else {
            StickerBlob(symbol: sticker.symbolName, label: sticker.prompt, size: min(item.size.width, item.size.height))
        }
    }

    @ViewBuilder private func textView(_ block: TextBlock) -> some View {
        if isEditingText {
            // Words straight on the page (#205): no chip behind them, only
            // the block's own background if it has one.
            TextField(
                "Say something...",
                text: text,
                prompt: Text("Say something...").foregroundStyle(Palette.textSecondary),
                axis: .vertical
            )
                .font(TextFace.font(for: block))
                .lineSpacing(TextFace.lineSpacing(for: block))
                .foregroundStyle(Palette.color(named: block.colorName))
                .tint(Palette.color(named: block.colorName))
                .multilineTextAlignment(block.alignment.textAlignment)
                .focused(textFocus, equals: item.id)
                .onChange(of: textFocus.wrappedValue == item.id, initial: true) { _, focused in
                    if focused { TextOpenTiming.markFocused() }
                }
                // The dark keyboard of the handoff (screens 11-20), asked
                // for by SwiftUI itself, as the Mira chat field does: it
                // rises dark, never swapped from light mid-rise (#162: the
                // swap stalled the rise up to 365 ms). Every color on the
                // field is set explicitly, so nothing else turns dark.
                .environment(\.colorScheme, .dark)
                .accessibilityIdentifier("canvas.textEditor")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: block.alignment.frameAlignment)
                .padding(TextFace.inset)
                .textBlockBackground(block)
        } else {
            Text(block.text.isEmpty ? String(appCopy: "Say something...") : block.text)
                .font(TextFace.font(for: block))
                .lineSpacing(TextFace.lineSpacing(for: block))
                .foregroundStyle(
                    block.text.isEmpty
                        ? PageColor.textSecondary
                        : Palette.color(named: block.colorName)
                )
                .multilineTextAlignment(block.alignment.textAlignment)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: block.alignment.frameAlignment)
                .padding(TextFace.inset)
                .textBlockBackground(block)
        }
    }

    /// The marker's 42 pt pulse ring; the 30 pt tap circle sits inside it.
    static let soundRing: CGFloat = 42

    /// Handoff screen 09: the forest tap circle in its faint ring, then a
    /// frosted "tap to play" pill. Selected, the pill gives way to the note
    /// (or "Add a note") and the take's length.
    private func soundView(_ clip: SoundClip) -> some View {
        HStack(spacing: -1) {
            Button(action: onTogglePlay) {
                SoundMarkerGlyph(playing: isPlaying)
                    .frame(width: Self.soundRing, height: Self.soundRing)
                    .background(Circle().strokeBorder(PageColor.forest.opacity(0.2), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(isSelected)
            .accessibilityLabel(isPlaying ? Text("Stop") : Text("Play"))
            .accessibilityIdentifier("sound.play")

            if isSelected {
                Button(action: onEditNote) {
                    HStack(spacing: 6) {
                        Text(clip.note.isEmpty ? String(appCopy: "Add a note") : clip.note)
                            .font(PageSans.font(size: 13, weight: 500))
                            .foregroundStyle(clip.note.isEmpty ? PageColor.textSecondary : PageColor.ink)
                            .lineLimit(1)
                        Text(Self.timestamp(clip.duration))
                            .font(PageSans.font(size: 13, weight: 400))
                            .foregroundStyle(PageColor.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(
                        Capsule()
                            .fill(PageColor.onInk.opacity(0.9))
                            .overlay(Capsule().strokeBorder(PageColor.hairline, lineWidth: Metrics.hairline))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sound.note")
            } else {
                Text("tap to play")
                    .font(PageSans.font(size: 12, weight: 700))
                    .foregroundStyle(PageColor.forest)
                    .frame(width: 74, height: 24)
                    .background(
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().fill(Color.white.opacity(0.58)))
                            .overlay(Capsule().strokeBorder(pageRim ?? Color.white.opacity(0.4), lineWidth: 1))
                    )
                    .accessibilityIdentifier("sound.tapToPlay")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func timestamp(_ duration: TimeInterval) -> String {
        let total = max(1, Int(duration.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func tint(for ref: ImageRef) -> Color {
        let tints = [Palette.tan, Palette.sage, Palette.taupe]
        let index = abs(ref.displayName.hashValue) % tints.count
        return tints[index]
    }
}

/// The caret of the text being written, in global (window) points: the
/// first responder's insertion point. Nil when no text field has focus.
enum WrittenCaret {
    @MainActor
    static var frame: CGRect? {
        guard let input = UIResponder.currentFirstResponder as? UIView & UITextInput,
              let end = input.selectedTextRange?.end else { return nil }
        let caret = input.caretRect(for: end)
        guard !caret.isNull, !caret.isInfinite else { return nil }
        return input.convert(caret, to: nil)
    }
}

/// The selection in the block being written (#238), read and set through
/// `UITextInput` (iOS 17+: SwiftUI's field takes no selection binding
/// before iOS 18). The block's field is SwiftUI's own text view, which
/// carries the block's accessibility identifier; it keeps its selection
/// while the chat box has the caret, though it draws none.
@MainActor
enum WrittenSelection {
    static let identifier = "canvas.textEditor"

    /// The block's field: the first responder when it is the block's, else
    /// the one on screen.
    static var field: (UIView & UITextInput)? {
        if let responder = UIResponder.currentFirstResponder as? UIView & UITextInput,
           responder.accessibilityIdentifier == identifier { return responder }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] {
                if let found = find(in: window) { return found }
            }
        }
        return nil
    }

    private static func find(in view: UIView) -> (UIView & UITextInput)? {
        if let input = view as? UIView & UITextInput, view.accessibilityIdentifier == identifier { return input }
        for subview in view.subviews {
            if let found = find(in: subview) { return found }
        }
        return nil
    }

    /// The field's selection in UTF-16 units, and whether an input method
    /// is composing in it.
    static func selection(of input: UITextInput) -> (range: NSRange, composing: Bool)? {
        guard let range = input.selectedTextRange else { return nil }
        let start = input.offset(from: input.beginningOfDocument, to: range.start)
        let end = input.offset(from: input.beginningOfDocument, to: range.end)
        return (NSRange(location: start, length: max(0, end - start)), input.markedTextRange != nil)
    }

    static func words(of input: UITextInput) -> String? {
        input.textRange(from: input.beginningOfDocument, to: input.endOfDocument).flatMap(input.text(in:))
    }

    /// Selects `range` in the block's field, if it has the caret and holds
    /// `text`. Returns whether it did.
    @discardableResult
    static func select(_ range: NSRange, in text: String) -> Bool {
        guard let input = field, input.isFirstResponder, words(of: input) == text,
              let start = input.position(from: input.beginningOfDocument, offset: range.location),
              let end = input.position(from: start, offset: range.length),
              let textRange = input.textRange(from: start, to: end) else { return false }
        input.selectedTextRange = textRange
        return selection(of: input)?.range == range
    }

    /// Selects `range` once the field shows `text`, while it has the caret:
    /// SwiftUI gives words written through the page model to the field on a
    /// later update, which leaves the caret at the block's end (as for a
    /// rewrite, `selectWrittenWords`). About half a second at most.
    static func select(_ range: NSRange, onceItShows text: String) async {
        for _ in 0..<30 where field?.isFirstResponder == true {
            await Task.yield()
            if select(range, in: text) { return }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}

/// The writing keyboard stays dark while words are typed (screens 11-20).
/// The field's dark color scheme raises it dark, but with the field asking
/// for the default appearance, its first keystrokes turned it light. Once
/// it has landed, the field asks for the dark one outright and reloads it:
/// dark to dark, so nothing on screen changes, and later keystrokes keep
/// it dark (setting it without the reload did not).
enum WritingKeyboard {
    @MainActor
    static func keepDark() {
        guard let field = UIResponder.currentFirstResponder as? UITextView,
              field.keyboardAppearance != .dark else { return }
        field.keyboardAppearance = .dark
        field.reloadInputViews()
    }
}

/// Esc on a hardware keyboard ends the writing, as Back does (R1A). The
/// field takes Esc before SwiftUI's shortcuts see it, so a key command that
/// outranks it sits on the field's own controller while words are written
/// -- and steps aside while an input method composes (pinyin), whose Esc
/// cancels the composition as usual.
@MainActor
enum WritingEscape {
    static let pressed = Notification.Name("WritingEscape.pressed")

    private static let command: UIKeyCommand = {
        let command = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [],
                                   action: #selector(UIResponder.endWritingOnEscape))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }()
    private static weak var host: UIViewController?

    /// Esc ends the writing now (the -UITEST probe: XCUITest cannot press
    /// a hardware key).
    static var armed: Bool { host != nil }

    /// VoiceOver's two-finger scrub on a field being written (the block's
    /// or the chat box's) ends the writing too, as Back does. On the field's
    /// own view: SwiftUI's escape actions, the text chrome's among them,
    /// never reach a text field's view (#236).
    private static let voiceOverEscape: () -> Bool = {
        NotificationCenter.default.post(name: pressed, object: nil)
        return true
    }
    private static let escapeBlockSetter = NSSelectorFromString("setAccessibilityPerformEscapeBlock:")

    /// On while the field being written has the keyboard and no marked text.
    static func follow() {
        // SwiftUI's own text view (VerticalTextView on iOS 26), not a
        // UITextView: any field taking text input.
        let field = UIResponder.currentFirstResponder
        if let field, field is UITextInput, field.responds(to: escapeBlockSetter) {
            field.accessibilityPerformEscapeBlock = voiceOverEscape
        }
        if let field, let input = field as? UITextInput, input.markedTextRange == nil {
            guard host == nil else { return }
            // The nearest controller up the field's responder chain: the
            // editor's own, presented or not.
            var responder = field.next
            while let next = responder, !(next is UIViewController) { responder = next.next }
            guard let controller = responder as? UIViewController else { return }
            controller.addKeyCommand(command)
            host = controller
        } else {
            stop()
        }
    }

    static func stop() {
        host?.removeKeyCommand(command)
        host = nil
    }
}

extension UIResponder {
    private static weak var found: UIResponder?

    @objc fileprivate func endWritingOnEscape() {
        NotificationCenter.default.post(name: WritingEscape.pressed, object: nil)
    }

    static var currentFirstResponder: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(captureFirstResponder), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func captureFirstResponder() {
        UIResponder.found = self
    }
}

/// Plays one sound clip at a time; `playingID` drives the marker's state.
@MainActor
@Observable
final class SoundPlayer {
    private var player: AVAudioPlayer?
    private var stopTask: Task<Void, Never>?
    var playingID: UUID?

    func toggle(clip: SoundClip, store: SoundFileStore) {
        if playingID == clip.id {
            stop()
            return
        }
        stop()
        guard store.exists(fileName: clip.fileName),
              let audioPlayer = try? AVAudioPlayer(contentsOf: store.url(forFileName: clip.fileName)) else {
            return
        }
        #if os(iOS)
        // Playback category so markers are audible with the silent switch on.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        player = audioPlayer
        audioPlayer.play()
        playingID = clip.id
        stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(audioPlayer.duration + 0.2))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        player?.stop()
        player = nil
        playingID = nil
    }
}
