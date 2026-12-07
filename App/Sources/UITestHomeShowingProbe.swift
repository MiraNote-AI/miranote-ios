#if DEBUG
import SwiftUI
import UIKit

/// -UITEST probe (#293): the frames in which Home was on screen -- in the
/// window, with no cover all the way up over it -- counted every frame and
/// read through `DebugStateProbe` ("homeFrames"). A test cannot look
/// during a swipe or a cover's slide; this does.
enum HomeShowing {
    // Bumped on the main thread (a display link); a test counter, not state.
    nonisolated(unsafe) static var frames = 0
}

/// Behind Home's own screen: counts the frames it shows.
struct HomeShowingProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> HomeShowingView { HomeShowingView() }

    func updateUIView(_ view: HomeShowingView, context: Context) {}
}

final class HomeShowingView: UIView {
    private var link: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil, ProcessInfo.processInfo.arguments.contains("-UITEST") else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        if isShowing { HomeShowing.frames += 1 }
    }

    /// On screen, and not under a cover that is all the way up: a cover
    /// sliding in or out shows Home around it.
    private var isShowing: Bool {
        guard let window, convert(bounds, to: window).intersects(window.bounds) else { return false }
        var presented = window.rootViewController?.presentedViewController
        while let cover = presented {
            // Where the cover is drawn now, mid-slide included.
            let layer = cover.view.layer.presentation() ?? cover.view.layer
            let drawn = layer.convert(layer.bounds, to: nil)
            if cover.view.window != nil, drawn.insetBy(dx: -1, dy: -1).contains(window.bounds) { return false }
            presented = cover.presentedViewController
        }
        return true
    }
}
#endif
