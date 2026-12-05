#if DEBUG
/// -UITEST probe: the last words the app announced to VoiceOver, shown on
/// the debug state probe -- a test cannot hear an announcement.
enum UITestAnnouncement {
    // Set and read on the main thread (actions, view bodies); a test
    // record, not state.
    nonisolated(unsafe) static var last = ""
    /// Every line `said` has recorded since launch, oldest first: the
    /// probe shows them, so a test sees a line was said once, or not at all.
    nonisolated(unsafe) static var all: [String] = []

    static func said(_ words: String) {
        last = words
        all.append(words)
    }
}
#endif
