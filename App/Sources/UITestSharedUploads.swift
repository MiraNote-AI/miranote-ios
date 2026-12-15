#if DEBUG
import MiraNoteKit

/// -UITEST seams for adding pages (ios #320), on the in-memory server:
///
/// - `-SHARED-UPLOAD-SLOW`: every file's upload takes 8 s, so a test sees
///   a page "Uploading" before it is done;
/// - `-SHARED-UPLOAD-REFUSED`: the next file registration is refused for a
///   full quota (`quota_exceeded`), so the page shows "Couldn't upload".
@MainActor
enum UITestSharedUploads {
    static func apply(_ api: FakeSharingAPI, arguments: [String]) {
        if arguments.contains("-SHARED-UPLOAD-SLOW") {
            api.gate = { route in
                if route == "PUT storage" { try? await Task.sleep(for: .seconds(8)) }
            }
        }
        if arguments.contains("-SHARED-UPLOAD-REFUSED") {
            api.failures["POST asset"] = [
                .refused(status: 429, reason: .quotaExceeded(used: 1_000_000_000, limit: 1_000_000_000), detail: nil)
            ]
        }
    }
}
#endif
