import MiraNoteKit
import SwiftUI
import UIKit

/// Minimal camera bridge; unavailable in the simulator.
struct CameraCapture: UIViewControllerRepresentable {
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let dismiss: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onCapture = onCapture
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}

/// The Image tool's Camera sheet: the system camera, its photo handed over
/// downscaled for the canvas (nil when it could not be). Under -UITEST
/// -CAMERA_COVER a stand-in camera hands over a canned photo instead: the
/// system camera cannot be driven, and the simulator has none.
struct CameraSheet: View {
    var onPhoto: (Data?) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool {
        #if DEBUG
        if UITestCameraStub.isOn { return true }
        #endif
        return CameraCapture.isAvailable
    }

    var body: some View {
        #if DEBUG
        if UITestCameraStub.isOn {
            UITestCameraStub {
                onPhoto(MockImageStudioService.tinyPNG)
                dismiss()
            }
        } else {
            camera
        }
        #else
        camera
        #endif
    }

    private var camera: some View {
        CameraCapture { onPhoto($0.downscaled()) }
            .ignoresSafeArea()
    }
}

/// The Image and Sticker panels show the page read-only in the canvas card
/// above their sheets; a tap on it returns to the canvas. Only the page
/// counts, not the margins beside it. The tap is read on the full-width row
/// and tested by position: a gesture on the page alone also fired from the
/// margins (touch slop hands a near-miss to the nearest tappable view).
struct PagePreview: View {
    let memory: Memory
    /// Where the canvas stood: the preview opens on the same part of the page.
    var scroll: CanvasScrollMemory
    var onTapPage: () -> Void

    var body: some View {
        GeometryReader { geo in
            // The page scales up to fill the card, as on the canvas.
            let cardWidth = geo.size.width - 2 * Metrics.canvasInset
            let scale = CanvasCard.pageScale(rowWidth: geo.size.width)
            // Shown where the canvas stood: the page laid out shifted by its
            // scroll, not scrolled -- the inert page takes no touch, and a
            // scroll asked for while the panel came in was lost (#127
            // review: the preview opened on the page's top). Padding, not
            // offset, so VoiceOver's frames move with it.
            StaticPageView(memory: memory, showsSound: false)
                .scaleEffect(scale, anchor: .topLeading)
                .padding(.top, -scroll.offset * scale)
                .frame(width: max(0, cardWidth), height: geo.size.height, alignment: .topLeading)
                .canvasCard()
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    let left = (geo.size.width - cardWidth) / 2
                    guard point.x >= left, point.x <= left + cardWidth else { return }
                    onTapPage()
                }
        }
    }
}
