#if DEBUG
import MiraNoteKit
import UIKit

/// -UITEST seams for "Sam is adding to this page" and the reader's 10 s
/// refresh (ios #340), on `-SHARED-STORY`'s in-memory server:
///
/// - `-SHARED-PRESENCE`: Sam has "Sintra" (made together) and his own
///   "Pasteis" open in his editor at launch; his phone says so again every
///   20 s, as `SharedPresenceSender` does;
/// - `-SHARED-PRESENCE-ANN`: Ann has "Sintra" open too;
/// - `-SHARED-PRESENCE-STOPS`: once "Sintra" shows in the reader here, Sam
///   closes his editor on it;
/// - `-SHARED-PRESENCE-SAVES`: once "Sintra" shows in the reader here, Sam
///   saves a line and a photo to it.
@MainActor
enum UITestSharedPresence {
    private static var api: FakeSharingAPI?
    /// The editors open on other phones: who, and which page.
    private static var open: [(user: String, page: UUID)] = []
    /// What happens on the server once "Sintra" shows in the reader.
    private static var onSintra: (() -> Void)?

    static func apply(_ api: FakeSharingAPI, arguments: [String]) {
        guard arguments.contains("-SHARED-PRESENCE"), let sintra = UITestSharedStory.sintra,
              let pasteis = UITestSharedStory.pasteis else { return }
        self.api = api
        let sam = UITestSharedStory.sam
        open = [(sam, sintra), (sam, pasteis)]
        if arguments.contains("-SHARED-PRESENCE-ANN") { open.append((UITestSharedStory.ann, sintra)) }
        if arguments.contains("-SHARED-PRESENCE-STOPS") {
            onSintra = {
                open.removeAll { $0.user == sam && $0.page == sintra }
                api.serverStopEditing(sam, page: sintra, in: UITestSharedStory.lisbon)
            }
        }
        if arguments.contains("-SHARED-PRESENCE-SAVES") {
            onSintra = { UITestSharedStory.samSavesSintra(api) }
        }
        renew()
        Task {
            while true {
                try? await Task.sleep(nanoseconds: UInt64(SharedPresenceSender.interval * 1_000_000_000))
                renew()
            }
        }
    }

    /// The reader showed a page (`SharedReadingView`).
    static func readerAppeared(_ pageID: UUID) {
        guard pageID == UITestSharedStory.sintra, let step = onSintra else { return }
        onSintra = nil
        step()
    }

    private static func renew() {
        for row in open {
            api?.serverSetEditing(row.user, page: row.page, in: UITestSharedStory.lisbon)
        }
    }
}
#endif
