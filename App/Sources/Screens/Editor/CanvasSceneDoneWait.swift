import Foundation
import MiraNoteKit
import SwiftUI
import UIKit

// MARK: - Done's wait for a take's words

extension CanvasScene {
    /// Done while the words are on their way: the session stays open until
    /// they land (then Done completes), or for at most `doneWaitCap` in the
    /// foreground -- then it ends without them, an empty block going as
    /// usual.
    func waitForWordsThenEnd() {
        guard doneWaiting == nil else { return }
        startDoneCap()
    }

    /// The cap from now, any earlier timer's token replaced.
    private func startDoneCap() {
        let wait = UUID()
        doneWaiting = wait
        Task {
            try? await Task.sleep(for: Self.doneWaitCap)
            // A wait begun as the app left: its cap starts on return.
            guard doneWaiting == wait, UIApplication.shared.applicationState == .active else { return }
            dictationTarget = nil
            finishWaitingDone(caught: false)
        }
    }

    /// Done's wait, if one is on, gets its full cap again: back in the
    /// foreground, and as a take cut off by a trip away is sent again.
    func restartDoneCap() {
        if doneWaiting != nil { startDoneCap() }
    }

    /// The app leaves the foreground during Done's wait: the cap stops
    /// counting until it is back, and the request gets background time to
    /// finish (#379).
    func holdDoneCap(inBackground: Bool) {
        guard doneWaiting != nil else { return }
        doneWaiting = UUID()
        if inBackground { stopTakeInBackground { lastTake } }
    }

    static let doneWaitCap: Duration = .seconds(10)

    /// Ends the writing, then does what the tap that asked for it does
    /// (deselect, select another element), if a tap did. A take turned away
    /// with a 429 or 503 keeps the writing open instead: its caption says
    /// why, and the mic's next tap sends it again. The chat box's words
    /// that Done dropped are gone all the same: the caption says that too.
    /// VoiceOver hears it at once: its cursor need not be on that mic.
    func finishWaitingDone(caught: Bool) {
        doneWaiting = nil
        let then = afterWritingDown
        afterWritingDown = nil
        if !caught, let held = keptTake, held.into == .block {
            if boxWordsDropped {
                boxWordsDropped = false
                let caption = String(appCopy: "\(held.caption) What you said to Mira wasn't kept.")
                heldTake = HeldTake(audio: held.audio, id: held.id, into: held.into, caption: caption)
                showHint(caption, about: held.into)
            }
            if let hint = dictationHint {
                AccessibilityNotification.Announcement(hint).post()
                #if DEBUG
                UITestAnnouncement.said(hint)
                #endif
            }
            // The keyboard was swiped down to end the writing: it comes back.
            if textFocus == nil, !writingAskFocus, colorRequest == nil { refocusEditedText() }
            return
        }
        endTextEditing()
        then?()
        if !caught { flashHint(String(appCopy: "Couldn't catch those words.")) }
    }
}
