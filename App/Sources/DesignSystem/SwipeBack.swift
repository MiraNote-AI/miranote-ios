import SwiftUI
import UIKit

/// Every pushed screen hides the system bar and draws its own back button,
/// which also turns off UIKit's edge swipe back. This turns the swipe back
/// on: it pops exactly as each screen's back button does (`path.removeLast()`).
/// The extension applies to every UINavigationController in the process,
/// including system ones such as the camera's UIImagePickerController.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        // Only with a screen to go back to and no push or pop under way, as
        // UIKit's own delegate does: otherwise the stack can get stuck
        // mid-transition. A screen with an edge swipe of its own
        // (`View.edgeSwipe`) is not popped: its swipe does what its back
        // button does instead.
        return viewControllers.count > 1 && transitionCoordinator == nil && !topHasOwnEdgeSwipe
    }

    private var topHasOwnEdgeSwipe: Bool {
        view.gestureRecognizers?.contains { ($0 as? EdgeSwipeRecognizer)?.isOnTop == true } ?? false
    }
}

extension View {
    /// The edge swipe on this pushed screen runs `action`, as its back button
    /// does, in place of UIKit's interactive pop, which drags the screen off
    /// the one under it. For a back button that does not go to that screen
    /// (Reading's Back to the Mira chat, #293). Nil keeps the pop.
    func edgeSwipe(_ action: (() -> Void)?) -> some View {
        background {
            if let action { EdgeSwipe(action: action) }
        }
    }
}

/// The view behind `View.edgeSwipe`: while its screen is on top of its
/// navigation stack, an edge swipe there runs `action` once it is
/// recognized -- when UIKit's pop would have started to drag.
private struct EdgeSwipe: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> EdgeSwipeView { EdgeSwipeView(action: action) }

    func updateUIView(_ view: EdgeSwipeView, context: Context) { view.action = action }
}

private final class EdgeSwipeView: UIView {
    var action: () -> Void
    private let swipe = EdgeSwipeRecognizer()

    init(action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        swipe.edges = .left
        swipe.screen = self
        swipe.delegate = swipe
        swipe.addTarget(self, action: #selector(swiped))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The swipe lives on the navigation controller's view, beside UIKit's
    /// pop, while this screen is in a window.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        swipe.view?.removeGestureRecognizer(swipe)
        guard window != nil, let navigation = enclosingNavigation else { return }
        navigation.view.addGestureRecognizer(swipe)
    }

    @objc private func swiped() {
        if swipe.state == .began { action() }
    }

    private var enclosingNavigation: UINavigationController? {
        var responder = next
        while let current = responder {
            if let navigation = current as? UINavigationController { return navigation }
            responder = current.next
        }
        return nil
    }
}

/// An edge swipe that stands for one screen (`View.edgeSwipe`). It begins
/// only while that screen is on top, as UIKit's pop does.
private final class EdgeSwipeRecognizer: UIScreenEdgePanGestureRecognizer, UIGestureRecognizerDelegate {
    weak var screen: UIView?

    /// Its screen is the top one, with no push or pop under way.
    var isOnTop: Bool {
        guard let screen, screen.window != nil,
              let navigation = view?.next as? UINavigationController,
              let top = navigation.topViewController?.view else { return false }
        return screen.isDescendant(of: top) && navigation.transitionCoordinator == nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { isOnTop }
}
