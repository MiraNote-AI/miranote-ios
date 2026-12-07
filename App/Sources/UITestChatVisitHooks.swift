#if DEBUG
import UIKit

/// -UITEST ways into states of the Mira chat's visit that no tap reaches
/// (#293); HomeFlow does what they ask.
@MainActor
enum ChatVisitHooks {
    private static var openedCoverInTheGap = false
    private static var openedCoverInTheSwapGap = false

    /// `-COVER_IN_CHAT_GAP`: the first time an editor the chat opened goes,
    /// another cover opens before the chat is back, as a push story or a
    /// tap on "Start a memory" could while a timer held the chat back.
    static func coverInTheGap(homeIsBare: Bool, open: () -> Void) {
        guard ProcessInfo.processInfo.arguments.contains("-COVER_IN_CHAT_GAP"),
              !openedCoverInTheGap, homeIsBare else { return }
        openedCoverInTheGap = true
        open()
    }

    /// `-COVER_IN_CHAT_SWAP_GAP`: the same race as `coverInTheGap`, for
    /// one of the chat's own "open X" actions (Canvas, a found page, a
    /// drafted page) instead of the chat coming back (#299). Its own
    /// flag: driving one of these swaps must not also fire the other
    /// hook off its own chat-opened draft card.
    static func coverInTheSwapGap(homeIsBare: Bool, open: () -> Void) {
        guard ProcessInfo.processInfo.arguments.contains("-COVER_IN_CHAT_SWAP_GAP"),
              !openedCoverInTheSwapGap, homeIsBare else { return }
        openedCoverInTheSwapGap = true
        open()
    }

    /// At launch: `-STRAY_CHAT cover` raises the chat's cover with no chat;
    /// `-STRAY_CHAT page` opens a page that goes back to a chat there is
    /// none of. `-ANIMATION_SPEED <x>` runs every animation at x its speed,
    /// as a slow device might.
    static func atLaunch(openCover: () -> Void, openPage: () -> Void) {
        let speed = UserDefaults.standard.float(forKey: "ANIMATION_SPEED")
        if speed > 0 {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            for window in windows { window.layer.speed = speed }
        }
        switch UserDefaults.standard.string(forKey: "STRAY_CHAT") {
        case "cover": openCover()
        case "page": openPage()
        default: break
        }
    }
}
#endif
