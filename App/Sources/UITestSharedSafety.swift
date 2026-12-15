#if DEBUG
import MiraNoteKit

/// -UITEST seams for reports, blocks and suspension (ios #322), on the
/// in-memory server, with any seeded collection:
///
/// - `-SHARED-SUSPENDED`: the writer's sharing is suspended (api #178):
///   joins and every write that adds or changes content, names or
///   membership answer 403 `suspended`;
/// - `-SHARED-BLOCKED-SAM`: the writer blocked Sam Park earlier, so the
///   first pull hides his pages;
/// - `-SHARED-REPORT-RATE`: the first report answers 429 `rate_limited`.
@MainActor
enum UITestSharedSafety {
    static func apply(_ api: FakeSharingAPI, arguments: [String]) {
        api.suspended = arguments.contains("-SHARED-SUSPENDED")
        if arguments.contains("-SHARED-BLOCKED-SAM") { api.serverBlock(UITestSharedStory.sam) }
        if arguments.contains("-SHARED-REPORT-RATE") {
            api.failures["POST report"] = [.rateLimited(retryAfter: 3600)]
        }
    }
}
#endif
