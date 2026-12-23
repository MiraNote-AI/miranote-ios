import MiraNoteKit
import PhotosUI
import SwiftUI

/// Handoff screen 02's composer surface (342x54, r27, paper at 92% with a
/// white rim) holding the shared Mira composer (`MiraComposer`): "+" on
/// the left, the field, the mic, and the round Send once there is
/// something to send. No emoji button.
///
/// Voice is voice-to-text: tap the mic, then the check; the words land at
/// the caret for editing, and nothing is sent until the user taps Send.
/// "+" opens a glass tray with Photos and Camera; picked photos stage as
/// thumbnails inside the composer.
struct MiraChatComposer: View {
    @Bindable var viewModel: ChatViewModel
    /// The chat opened with nothing said yet: the field takes the keyboard.
    var focusOnAppear = false

    @State private var trayOpen = false
    @State private var showPicker = false
    @State private var showCamera = false
    @State private var pickerItems: [PhotosPickerItem] = []
    /// The field's caret, a UTF-16 offset: dictated words land there.
    @State private var caret: Int?
    /// The caret when the mic was tapped (the field gives up the keyboard).
    @State private var takeCaret: Int?
    /// Staged photos' thumbnails, decoded once per photo.
    @State private var thumbnails: [StagedPhoto.ID: UIImage] = [:]
    @State private var fieldFocused = false
    /// `focusOnAppear` has given the field the keyboard.
    @State private var openedFocused = false

    var body: some View {
        VStack(spacing: 12) {
            if let hint = viewModel.hint {
                hintRow(hint)
            }
            if trayOpen {
                tray
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            surface
        }
        .padding(.horizontal, Metrics.chromeInset)
        .padding(.bottom, 8)
        .animation(.easeOut(duration: 0.2), value: trayOpen)
        .animation(.easeOut(duration: 0.15), value: showsSend)
        .animation(.easeOut(duration: 0.15), value: viewModel.staged.count)
        .onChange(of: fieldFocused) { _, focused in
            if focused { trayOpen = false }
        }
        .onChange(of: viewModel.draft) { viewModel.hint = nil }
        // Only once: closing a cover over the chat (the camera) runs onAppear
        // again, and must not raise the keyboard.
        .onAppear {
            guard focusOnAppear, !openedFocused else { return }
            openedFocused = true
            fieldFocused = true
        }
        .photosPicker(
            isPresented: $showPicker,
            selection: $pickerItems,
            maxSelectionCount: max(1, ChatViewModel.maxStagedImages - viewModel.staged.count - viewModel.loadingImages),
            matching: .images
        )
        .onChange(of: pickerItems) { _, items in stagePicked(items) }
        .fullScreenCover(isPresented: $showCamera) { camera }
    }

    @ViewBuilder private var camera: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            UITestCameraStub {
                viewModel.stageImage(MockImageStudioService.tinyPNG)
                showCamera = false
            }
        } else {
            systemCamera
        }
        #else
        systemCamera
        #endif
    }

    private var systemCamera: some View {
        CameraCapture { image in
            if let data = image.downscaled() { viewModel.stageImage(data) }
        }
        .ignoresSafeArea()
    }

    // MARK: - Surface

    private var surface: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !viewModel.staged.isEmpty || viewModel.loadingImages > 0 {
                stagedStrip
            }
            MiraComposer(
                dictation: dictation,
                hasWords: showsSend,
                canSend: viewModel.canSend,
                // A take's hint over the composer: VoiceOver hears it on
                // the mic too. A photo's is not the mic's.
                micNote: viewModel.hint.flatMap { $0.aboutATake ? $0.text : nil },
                names: .init(mic: "chat.mic", send: "chat.send", cancel: "chat.voice.cancel",
                             finish: "chat.voice.finish", listening: "chat.voice.recording",
                             writingDown: "chat.voice.writingDown"),
                onMic: startVoice,
                onCancel: viewModel.cancelVoice,
                onFinish: finishVoice,
                onSend: { Task { await viewModel.sendDraft() } },
                // Leaving the chat or the app stops the mic; nothing is kept.
                onSystemStop: viewModel.cancelVoice,
                leading: {
                    circleButton(symbol: "plus", label: "Add photos", id: "chat.plus") {
                        fieldFocused = false
                        trayOpen.toggle()
                    }
                },
                field: { field }
            )
        }
        .padding(10)
        .frame(minHeight: 54)
        .background(
            RoundedRectangle(cornerRadius: 27)
                .fill(Color(hex: 0xF8F5EC).opacity(0.92))
                .overlay(RoundedRectangle(cornerRadius: 27).strokeBorder(Color.white.opacity(0.72), lineWidth: 1))
        )
    }

    /// The design's mode-tile look: tool surface, hairline rim, ink glyph.
    private func circleButton(symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(Palette.toolSurface)
                        .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
                )
                .padding(5)
                .contentShape(Circle())
                .padding(-5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(copy: label))
        .accessibilityIdentifier(id)
    }

    private var field: some View {
        // WeChat's field: one line growing to four. The keyboard's Send key
        // sends through sendDraft (so its guards apply) and the keyboard
        // stays up for the next message; a paste never sends.
        ChatTextView(text: $viewModel.draft, isFocused: $fieldFocused, font: Sans.uiFont(size: 17, weight: 400),
                     caret: $caret) {
            Task { await viewModel.sendDraft() }
        }
        .frame(maxWidth: .infinity, minHeight: ChatTextView.minHeight, alignment: .leading)
        .overlay(alignment: .leading) {
            if viewModel.draft.isEmpty {
                Text("Ask Mira anything...")
                    .font(Sans.font(size: 17, weight: 400))
                    .foregroundStyle(ChatMetrics.muted)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Voice

    private var dictation: ComposerDictation {
        switch viewModel.voice {
        case .idle: return .idle
        case .recording(let since): return .listening(since: since)
        case .transcribing: return .writingDown
        }
    }

    private var showsSend: Bool {
        !viewModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !viewModel.staged.isEmpty || viewModel.loadingImages > 0
    }

    /// The keyboard goes down while the mic listens; the words will land
    /// where the caret was.
    private func startVoice() {
        trayOpen = false
        takeCaret = caret
        fieldFocused = false
        // A take the transcriber turned away is sent again, not recorded
        // anew (#311).
        if viewModel.holdsTake {
            finishVoice()
            return
        }
        viewModel.startVoice()
    }

    /// The words land at the caret with the keyboard up, ready to fix.
    private func finishVoice() {
        Task {
            guard let landed = await viewModel.finishVoice(at: takeCaret) else { return }
            caret = landed
            fieldFocused = true
        }
    }

    private func hintRow(_ hint: ChatHint) -> some View {
        HStack(spacing: 8) {
            Text(hint.text)
                .font(Sans.font(size: 13, weight: 500))
                .foregroundStyle(ChatMetrics.muted)
                .multilineTextAlignment(.center)
            if hint.opensSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Settings", destination: url)
                    .font(Sans.font(size: 13, weight: 700))
                    .foregroundStyle(Palette.ink)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.hint")
    }

    // MARK: - Photos

    /// The WeChat attachment panel in the handoff's glass-sheet language
    /// with screen 27's photo-edit tiles.
    private var tray: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add to your message")
                .font(Sans.font(size: 20, weight: 700))
                .foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                trayTile("Photos", symbol: "photo.on.rectangle", id: "chat.tray.photos") {
                    trayOpen = false
                    showPicker = true
                }
                trayTile("Camera", symbol: "camera", id: "chat.tray.camera") {
                    trayOpen = false
                    openCamera()
                }
            }
        }
        .padding(.horizontal, 21)
        .padding(.top, 17)
        .padding(.bottom, 19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 30)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 30).fill(Palette.paper.opacity(0.56)))
                .overlay(RoundedRectangle(cornerRadius: 30).strokeBorder(Color.white.opacity(0.46), lineWidth: 1))
                .shadow(color: Palette.ink.opacity(0.1), radius: 13, y: 12)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.tray")
    }

    private func trayTile(_ label: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 17))
                Text(copy: label)
                    .font(Sans.font(size: 13, weight: 700))
            }
            .foregroundStyle(ChatMetrics.muted)
            .frame(width: 62, height: 48)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .fill(Palette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.black.opacity(0.04), lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canStageMoreImages)
        .opacity(viewModel.canStageMoreImages ? 1 : 0.45)
        .accessibilityIdentifier(id)
    }

    private var stagedStrip: some View {
        HStack(spacing: 8) {
            ForEach(Array(viewModel.staged.enumerated()), id: \.element.id) { index, photo in
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let image = thumbnails[photo.id] {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Palette.cardFill
                        }
                    }
                    .frame(width: 56, height: 56)
                    .task(id: photo.id) {
                        if thumbnails[photo.id] == nil { thumbnails[photo.id] = UIImage(data: photo.data) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityElement()
                    .accessibilityLabel("Photo \(index + 1) to send")
                    .accessibilityAddTraits(.isImage)
                    .accessibilityIdentifier("chat.staged.\(index)")

                    let label = String(appCopy: "Remove photo \(index + 1)")
                    removeBadge(label: label, id: "chat.staged.\(index).remove") {
                        viewModel.removeStagedImage(at: index)
                    }
                }
            }
            // Picks still loading hold their place (and Send) -- until they
            // load, time out, or are removed here.
            ForEach(viewModel.loadingPicks, id: \.self) { pick in
                ZStack(alignment: .topTrailing) {
                    ProgressView()
                        .frame(width: 56, height: 56)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.cardFill))
                        .accessibilityLabel("Photo loading")
                        .accessibilityIdentifier("chat.staged.loading")
                    removeBadge(label: String(appCopy: "Remove the loading photo"), id: "chat.staged.loading.remove") {
                        viewModel.removeLoadingPick(pick)
                    }
                }
            }
        }
        .padding(.top, 4)
        .onChange(of: viewModel.staged) { _, staged in
            let ids = Set(staged.map(\.id))
            thumbnails = thumbnails.filter { ids.contains($0.key) }
        }
    }

    /// The ink x on a staged photo's corner.
    private func removeBadge(label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Palette.onInk)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Palette.ink))
                .padding(10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: 14, y: -14)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// Picks load side by side, counted toward the four; Send waits for
    /// them, and one that cannot load (or takes too long) says so.
    private func stagePicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pickerItems = []
        let loaders: [@Sendable () async -> Data?] = items.map { item in
            {
                guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
                return UIImage(data: data)?.downscaled()
            }
        }
        Task { await viewModel.stagePhotos(loaders) }
    }

    private func openCamera() {
        #if DEBUG
        // UI tests cannot drive the system camera: they stage a canned
        // photo here to exercise the send path, or with -CAMERA_COVER go
        // through the cover with a stand-in camera.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITEST") {
            if arguments.contains("-CAMERA_COVER") {
                showCamera = true
            } else {
                viewModel.stageImage(MockImageStudioService.tinyPNG)
            }
            return
        }
        #endif
        if CameraCapture.isAvailable {
            showCamera = true
            return
        }
        viewModel.hint = ChatHint(text: String(appCopy: "This device has no camera -- try Photos instead."))
    }
}
