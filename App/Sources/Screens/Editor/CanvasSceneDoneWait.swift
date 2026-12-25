import Foundation
import MiraNoteKit

// MARK: - Done's wait for a take's words

extension CanvasScene {
    /// Done while the words are on their way: the session stays open until
    /// they land (then Done completes), or for at most `doneWaitCap` -- then
    /// it ends without them, an empty block going as usual.
    func waitForWordsThenEnd() {
        guard doneWaiting == nil else { return }
        let wait = UUID()
        doneWaiting = wait
        Task {
            try? await Task.sleep(for: Self.doneWaitCap)
            guard doneWaiting == wait else { return }
            dictationTarget = nil
            finishWaitingDone(caught: false)
        }
    }

    static let doneWaitCap: Duration = .seconds(10)

    /// Ends the writing, then does what the tap that asked for it does
    /// (deselect, select another element), if a tap did.
    func finishWaitingDone(caught: Bool) {
        doneWaiting = nil
        let then = afterWritingDown
        afterWritingDown = nil
        endTextEditing()
        then?()
        if !caught { flashHint(String(appCopy: "Couldn't catch those words.")) }
    }
}
