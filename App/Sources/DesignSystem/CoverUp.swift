import SwiftUI
import UIKit

extension View {
    /// Runs `action` once the full-screen cover holding this view is up:
    /// when its slide in has finished, or at once if it has already. Once
    /// per showing -- not again when a cover over it (the camera) goes.
    /// What follows a cover keys off this, not off a guess at how long the
    /// slide takes (#293).
    func onCoverUp(_ action: @escaping () -> Void) -> some View {
        background(CoverUp(action: action))
    }
}

private struct CoverUp: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> CoverUpView { CoverUpView(action: action) }

    func updateUIView(_ view: CoverUpView, context: Context) { view.action = action }
}

private final class CoverUpView: UIView {
    var action: () -> Void
    private var shown = false

    init(action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !shown else { return }
        shown = true
        guard let transition = owner?.transitionCoordinator else {
            // Up already: after this layout pass, not inside it.
            Task { @MainActor [weak self] in self?.action() }
            return
        }
        transition.animate(alongsideTransition: nil) { [weak self] context in
            guard let self else { return }
            if context.isCancelled { shown = false } else { action() }
        }
    }

    /// The view controller showing this view: the cover's.
    private var owner: UIViewController? {
        var responder = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}
