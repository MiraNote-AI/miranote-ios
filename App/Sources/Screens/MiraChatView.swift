import AVFoundation
import MiraNoteKit
import SwiftUI

/// The MiraNote AI conversation. Home's ask bar opens it with no seed: the
/// field takes the keyboard at once for the first message. Asking Mira to
/// note something down yields a draft card that opens the editor.
struct MiraChatView: View {
    /// A first message to send on open (debug and catalog screens); with
    /// none the field takes the keyboard.
    var seed: String?
    var onExit: () -> Void = {}
    /// The header's Canvas pill: leave the chat for a blank page.
    var onOpenCanvas: () -> Void = {}
    var onOpenPage: (PageHit) -> Void = { _ in }
    /// Mira drafted a page from the conversation (in the message with that
    /// id); open it in the editor.
    var onOpenDraft: (ChatPageDraft, ChatMessage.ID) -> Void = { _, _ in }
    /// One of Home's toasts, shown over the chat that came back: "Kept as
    /// draft" for a page the chat opened and the user left (#293).
    var toast: SaveToast.Message?

    /// The conversation: Home's own while the user looks at a page it
    /// opened (#277), else this view's.
    @State private var visit: ChatVisit
    private var viewModel: ChatViewModel { visit.viewModel }
    private let imageStore = Self.photoStore

    /// Sent chat photos live only as long as the transcript (which is not
    /// saved): in tmp, out of Documents and backups, for iOS to purge.
    static let photoStore = ImageFileStore(directory: photoDirectory)

    init(
        visit: ChatVisit,
        seed: String? = nil,
        toast: SaveToast.Message? = nil,
        onExit: @escaping () -> Void = {},
        onOpenCanvas: @escaping () -> Void = {},
        onOpenPage: @escaping (PageHit) -> Void = { _ in },
        onOpenDraft: @escaping (ChatPageDraft, ChatMessage.ID) -> Void = { _, _ in }
    ) {
        _visit = State(initialValue: visit)
        self.seed = seed
        self.toast = toast
        self.onExit = onExit
        self.onOpenCanvas = onOpenCanvas
        self.onOpenPage = onOpenPage
        self.onOpenDraft = onOpenDraft
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            transcript
                // Above the field, which it leaves in view.
                .overlay(alignment: .bottom) { toastView }
            // Back from a page it opened, the chat is as it was: no keyboard
            // over the place the user was reading.
            MiraChatComposer(viewModel: viewModel, focusOnAppear: seed == nil && viewModel.messages.isEmpty)
        }
        .screenBackground()
        #if DEBUG
        .background { ChatPhotoFilesProbe() }
        .background(DebugStateProbe {
            var recording = false
            if case .recording = viewModel.voice { recording = true }
            return ["scene": "chat", "listening": ["chat": recording], "staged": viewModel.staged.count,
                    "loading": viewModel.loadingImages, "responding": viewModel.isResponding]
        })
        .onChange(of: viewModel.voice) { _, voice in
            if case .recording = voice { interruptAudioIfAsked() }
        }
        #endif
        .task { await viewModel.seedIfNeeded(seed) }
    }

    /// The way out to Home: the transcript is not kept, so neither are its
    /// photos. Not on disappear, which a cover over the chat (the camera)
    /// can trigger while the chat lives on, nor on opening a page, which
    /// comes back to the chat (#277): Home lets those go with the visit.
    private func leave(then action: () -> Void) {
        viewModel.discardSentPhotos()
        action()
    }

    /// As on Home: taps go through to the chat under it, and VoiceOver
    /// hears it once.
    @ViewBuilder private var toastView: some View {
        if let toast {
            SaveToast(message: toast)
                .id(toast)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }

    /// Handoff screen 02: Home on frosted white, Canvas on forest, no title.
    /// The design's center undo glyph is left out -- a conversation has
    /// nothing to undo.
    private var header: some View {
        HStack {
            Button("Home") { leave(then: onExit) }
                .buttonStyle(NavPill(prominent: false, surface: .chat, width: NavPill.leadingWidth))
                .accessibilityIdentifier("chat.home")
            Spacer()
            Button("Canvas", action: onOpenCanvas)
                // 70 wide like the way back (screen 02).
                .buttonStyle(NavPill(prominent: true, fill: Palette.forest, width: NavPill.leadingWidth))
                .accessibilityIdentifier("chat.canvas")
        }
        .padding(.horizontal, Metrics.chromeInset)
        // Pills at the design's y50 below the status bar.
        .padding(.top, 4)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Rhythm from the handoff: 22 between turns, 28 after the
                // quick-starts card.
                VStack(alignment: .leading, spacing: 22) {
                    MiraBubbleRow(
                        text: String(appCopy: "Hi, I'm Mira. Tell me what you want to remember, change, or create."),
                        secondary: String(appCopy: "You can start with a mood, a photo, a voice note, or a messy idea.")
                    )
                    quickStarts
                        .padding(.bottom, 6)
                    ForEach(viewModel.messages) { message in
                        VStack(alignment: .leading, spacing: 12) {
                            if message.role == .user {
                                UserBubbleRow(message: message, imageStore: imageStore)
                            } else {
                                MiraBubbleRow(text: message.text, markdown: true)
                            }
                            if let draft = message.pageDraft {
                                draftCard(draft, in: message.id)
                                    .padding(.leading, ChatMetrics.bubbleIndent)
                            }
                            if message.id == viewModel.failedTurn?.reply {
                                retryButton
                                    .padding(.leading, ChatMetrics.bubbleIndent)
                            }
                            if let pageHits = visit.hits[message.id], !pageHits.isEmpty {
                                hitsRow(pageHits)
                            }
                        }
                        .id(message.id)
                    }
                    if viewModel.isResponding {
                        TypingBubble().id("typing")
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Metrics.chromeInset)
                .padding(.top, 14)
                .padding(.bottom, 22)
            }
            .scrollDismissesKeyboard(.interactively)
            // Where the user was, for the way back from a page (#277).
            .scrollPosition(id: $visit.topMessage, anchor: .top)
            .onAppear {
                if let top = visit.topMessage { proxy.scrollTo(top, anchor: .top) }
            }
            .onChange(of: viewModel.messages.count) {
                collectHits()
                scrollToEnd(proxy)
            }
            .onChange(of: viewModel.isResponding) { scrollToEnd(proxy) }
            // The latest turn stays in view when the keyboard or the staged
            // photos take space from the bottom.
            .onChange(of: viewModel.stagedImages.count) { scrollToEnd(proxy) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                scrollToEnd(proxy)
            }
        }
    }

    /// Handoff screen 02's empty-state starters; each chip sends its label.
    private var quickStarts: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Quick starts")
                .font(Sans.font(size: 17, weight: 700))
                .foregroundStyle(Palette.ink)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    quickChip("Make a healing page", width: 132, seam: .bottom)
                    quickChip("Use my photos", width: 104, seam: .bottom)
                }
                HStack(spacing: 10) {
                    quickChip("Rewrite softer", width: 104, seam: .top)
                    quickChip("Build a layout", width: 108, seam: .top)
                }
            }
        }
        .padding(.leading, 21)
        .padding(.top, 15)
        .padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 30)
                .fill(Color.white.opacity(0.73))
                .overlay(RoundedRectangle(cornerRadius: 30).strokeBorder(Color.white.opacity(0.72), lineWidth: 1))
        )
    }

    /// Search runs for each new user message exactly once.
    private func collectHits() {
        for message in viewModel.messages where message.role == .user && visit.hits[message.id] == nil {
            visit.hits[message.id] = message.text.isEmpty ? [] : visit.findPages(message.text)
        }
    }

    private func hitsRow(_ pageHits: [PageHit]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("From your pages")
                .font(Sans.font(size: 13, weight: 500))
                .kerning(1.4)
                .foregroundStyle(Palette.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(pageHits) { hit in
                        Button {
                            onOpenPage(hit)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                PageCoverView(memory: hit.memory, coverWidth: 104, coverHeight: 128)
                                // Cover says the title; the caption says when.
                                Text(CaptionDate.string(for: hit.memory.memoryDate))
                                    .font(.miraCaption)
                                    .foregroundStyle(Palette.textSecondary)
                                    .lineLimit(1)
                                    .frame(width: 104, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // One label, on the button itself: the cover's words
                        // may carry the date too (the caption said it again),
                        // or may not. A new element around the button would
                        // leave the button under it as a second one.
                        .accessibilityLabel(Text(verbatim: hitLabel(hit.memory)))
                        .accessibilityIdentifier("chat.hit.\(hit.memory.title)")
                    }
                }
            }
        }
    }

    /// The drafted page, one tap from the editor ("AI offers, the human
    /// shapes" -- nothing files until the user says Done there).
    private func draftCard(_ draft: ChatPageDraft, in message: ChatMessage.ID) -> some View {
        Button {
            onOpenDraft(draft, message)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.forest)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.title.isEmpty ? String(appCopy: "New page") : draft.title)
                        .font(.miraCardTitle)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text("Draft ready -- open to shape it")
                        .font(.miraCaption)
                        .foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Palette.onInk)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Palette.hairline, lineWidth: Metrics.hairline)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.draft.open")
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            if viewModel.isResponding {
                proxy.scrollTo("typing", anchor: .bottom)
            } else if let last = viewModel.messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

extension MiraChatView {
    /// A chat of its own (debug and catalog screens).
    init(
        service: ChatService,
        transcription: VoiceTranscriptionService,
        studio: ImageStudioService,
        recorderFactory: @escaping @MainActor () -> AudioRecording,
        seed: String? = nil,
        onExit: @escaping () -> Void = {}
    ) {
        self.init(
            visit: ChatVisit(service: service, transcription: transcription, studio: studio,
                             recorderFactory: recorderFactory, findPages: { _ in [] }),
            seed: seed,
            onExit: onExit
        )
    }

    /// Where sent chat photos live; UI tests get the process's own folder,
    /// so a test can count it.
    static let photoDirectory: URL = {
        var name = photoFolder
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            name += "-uitest-\(ProcessInfo.processInfo.processIdentifier)"
        }
        #endif
        return FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
    }()

    private static let photoFolder = "ChatPhotos"

    /// A folder of sent chat photos, this launch's or another's.
    static func isPhotoFolder(_ name: String) -> Bool {
        name == photoFolder || name.hasPrefix(photoFolder + "-")
    }

    /// At launch: the photos a chat sent before the app was killed (#293).
    /// The visit lives in memory only, so no chat is back to show them, and
    /// no page holds them (a chat's draft carries its words, not its photos).
    static func forgetPhotosLeftBehind(in folder: URL = FileManager.default.temporaryDirectory) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where isPhotoFolder(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name, isDirectory: true))
        }
    }

    #if DEBUG
    /// -UITEST only: `-AUDIO_INTERRUPT_AFTER <ms>` interrupts the audio
    /// session that long after the mic goes live, as a call would, the way
    /// `CanvasScene` does it for the canvas (#218).
    func interruptAudioIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("-UITEST") else { return }
        let delay = UserDefaults.standard.integer(forKey: "AUDIO_INTERRUPT_AFTER")
        guard delay > 0 else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delay))
            guard case .recording = viewModel.voice else { return }
            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )
        }
    }
    #endif
}

extension MiraChatView {
    /// A found page's title and date, as VoiceOver hears its cover.
    func hitLabel(_ memory: Memory) -> String {
        let title = memory.title.isEmpty ? String(appCopy: "Untitled") : memory.title
        return title + ", " + CaptionDate.string(for: memory.memoryDate)
    }

    /// Sends its label in the app's language: it reads as the user's words.
    /// Its hit area reaches only halfway (3 pt) to the other row across
    /// `seam`, so the two rows' areas never overlap, and the rest of Apple's
    /// 44 pt (at least 10 pt) away from it, into the card's empty margin.
    private func quickChip(_ resource: LocalizedStringResource, width: CGFloat, seam: VerticalEdge) -> some View {
        let toSeam: CGFloat = 3, away = max(10, 44 - toSeam - TextScale.scaled(24))
        let above = seam == .top ? toSeam : away, below = seam == .bottom ? toSeam : away
        let label = String(appCopy: resource)
        return Button {
            Task { await viewModel.send(label) }
        } label: {
            Text(label)
                .font(Sans.font(size: 12, weight: 700))
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                // The handoff's widths fit its 12 pt labels: they grow with
                // the text size.
                .frame(width: TextScale.scaled(width), height: TextScale.scaled(24))
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.78))
                        .overlay(Capsule().strokeBorder(Color(hex: 0x9D9187).opacity(0.72), lineWidth: 1))
                )
                .padding(.top, above)
                .padding(.bottom, below)
                .contentShape(Rectangle())
                .padding(.top, -above)
                .padding(.bottom, -below)
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isResponding)
        .accessibilityIdentifier("chat.quick.\(resource.key)")
    }

    /// Under a failed reply: sends the same message again, without retyping.
    var retryButton: some View {
        // 44 pt to the finger, though the pill is 28: the gaps above and
        // below it (12 and 22 pt) are wider than the reach.
        let reach = max(5, (44 - TextScale.scaled(28)) / 2)
        return Button {
            Task { await viewModel.retry() }
        } label: {
            Text("Try again")
                .font(Sans.font(size: 12, weight: 700))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 14)
                .frame(height: TextScale.scaled(28))
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.78))
                        .overlay(Capsule().strokeBorder(Color(hex: 0x9D9187).opacity(0.72), lineWidth: 1))
                )
                .padding(.vertical, reach)
                .contentShape(Rectangle())
                .padding(.vertical, -reach)
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isResponding)
        .accessibilityIdentifier("chat.retry")
    }
}

/// Handoff screen 02 measures.
enum ChatMetrics {
    /// Avatar 36 + gap 10: where Mira's bubble starts.
    static let bubbleIndent: CGFloat = 46
    static let miraBubbleMaxWidth: CGFloat = 296
    static let userBubbleMaxWidth: CGFloat = 254
    /// The design's #81796F muted copy, kept at the palette's legible value.
    static let muted = Palette.textSecondary
}

/// Mira speaks from a translucent white bubble (r28) beside her "M" mark.
private struct MiraBubbleRow: View {
    var text: String
    var secondary: String?
    /// Replies carry light markdown (cited titles arrive bolded).
    var markdown = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            MiraMark()
                .padding(.top, 12)
            // 15 between the lines lands the secondary line at the design's
            // y61 (Josefin's iOS line box is shorter than the mock's).
            VStack(alignment: .leading, spacing: 15) {
                Text(markdown ? ChatMarkdown.body(text) : AttributedString(text))
                    .font(Sans.font(size: 16, weight: 400))
                    .foregroundStyle(Palette.ink)
                if let secondary {
                    Text(secondary)
                        .font(Sans.font(size: 13, weight: 400))
                        .lineSpacing(2)
                        .foregroundStyle(ChatMetrics.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 19)
            .padding(.top, 17)
            .padding(.bottom, secondary == nil ? 16 : 19)
            .background(ChatBubbleShape.mira)
            .frame(maxWidth: ChatMetrics.miraBubbleMaxWidth, alignment: .leading)
            Spacer(minLength: 0)
        }
    }
}

/// The user's words in ink on the right (r24, 13 pt); photos sit above.
private struct UserBubbleRow: View {
    let message: ChatMessage
    let imageStore: ImageFileStore

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                if !message.imageFileNames.isEmpty {
                    ChatPhotoStack(fileNames: message.imageFileNames, imageStore: imageStore)
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(Sans.font(size: 15, weight: 400))
                        .foregroundStyle(Palette.onInk)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                        .background(RoundedRectangle(cornerRadius: 24).fill(Palette.ink))
                }
            }
            .frame(maxWidth: ChatMetrics.userBubbleMaxWidth, alignment: .trailing)
        }
    }
}

/// Sent photos: one at up to 180 pt, several as a two-column grid inside
/// the same 180 pt column. Corners r24 like the bubble they belong to.
private struct ChatPhotoStack: View {
    let fileNames: [String]
    let imageStore: ImageFileStore

    var body: some View {
        if fileNames.count == 1 {
            ChatPhoto(fileName: fileNames[0], imageStore: imageStore, side: 180, corner: 24)
        } else {
            LazyVGrid(columns: [GridItem(.fixed(86), spacing: 8), GridItem(.fixed(86), spacing: 8)], spacing: 8) {
                ForEach(Array(fileNames.enumerated()), id: \.offset) { _, name in
                    ChatPhoto(fileName: name, imageStore: imageStore, side: 86, corner: 18)
                }
            }
            .frame(width: 180)
        }
    }
}

private struct ChatPhoto: View {
    let fileName: String
    let imageStore: ImageFileStore
    let side: CGFloat
    let corner: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Palette.cardFill
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Palette.ink.opacity(0.08), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("Photo you sent")
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("chat.message.photo")
        .task(id: fileName) {
            image = imageStore.data(forFileName: fileName).flatMap(UIImage.init(data:))
        }
    }
}

/// Mira's bubble surface: white at 79% (48% before Warm Light's lighter
/// paper, #354; as far from the paper as it was) with a white rim.
private enum ChatBubbleShape {
    static var mira: some View {
        RoundedRectangle(cornerRadius: 28)
            .fill(Color.white.opacity(0.79))
            .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(Color.white.opacity(0.72), lineWidth: 1))
    }
}

/// Three pulsing dots shown while the assistant is composing a reply.
private struct TypingBubble: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            MiraMark()
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Palette.textSecondary)
                        .frame(width: 7, height: 7)
                        .opacity(animating ? 1 : 0.35)
                        .animation(pulse(index), value: animating)
                }
            }
            .padding(.horizontal, 19)
            .padding(.vertical, 14.5)
            .background(ChatBubbleShape.mira)
            Spacer(minLength: 24)
        }
        .accessibilityHidden(true)
        .onAppear { animating = true }
    }

    private func pulse(_ index: Int) -> Animation? {
        guard !reduceMotion else { return nil }
        return .easeInOut(duration: 0.6).repeatForever().delay(Double(index) * 0.2)
    }
}

/// Mira's mark beside everything she says (handoff screens 02 and 06):
/// a 36 pt circle in the accent, "M" in Bold 15.
struct MiraMark: View {
    var body: some View {
        Text("M")
            .font(Sans.font(size: 15, weight: 700))
            .foregroundStyle(Palette.onInk)
            .frame(width: 36, height: 36)
            .background(Circle().fill(Palette.forest))
            .accessibilityHidden(true)
    }
}

extension ChatMarkdown {
    /// A reply in the 16 pt body, its bold runs set in Mulish Bold through
    /// `Sans`: the bold SwiftUI derives from the registered face brings a
    /// taller line box (#354).
    static func body(_ text: String) -> AttributedString {
        var styled = attributed(text)
        let bold = styled.runs
            .filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
            .map(\.range)
        for range in bold {
            styled[range].inlinePresentationIntent?.remove(.stronglyEmphasized)
            styled[range].swiftUI.font = Sans.font(size: 16, weight: 700)
        }
        return styled
    }
}
