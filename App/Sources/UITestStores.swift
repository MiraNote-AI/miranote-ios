import Foundation
import MiraNoteKit
import SwiftUI

extension StickerFavoritesStore {
    /// UI tests get a per-process scratch file so mock stickers from one
    /// run never leak into the next run's MY STICKERS row; everyone else
    /// gets the real persisted favorites.
    static func forCurrentProcess() -> StickerFavoritesStore {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("uitest-stickers-\(ProcessInfo.processInfo.processIdentifier).json")
            return StickerFavoritesStore(url: url)
        }
        #endif
        return StickerFavoritesStore()
    }
}

#if DEBUG
/// -UITEST only: how many files the pages' image store holds, for a test
/// to see a push draft's photo copies come and go.
struct ImageFilesProbe: View {
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-UITEST") {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let folder = ImageFileStore().url(forFileName: "probe").deletingLastPathComponent()
                let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
                // A plain number, as a test reads it: `Text("\(count)")`
                // writes 1927 files as "1,927".
                Text(verbatim: String(files?.count ?? 0))
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("debug.imageFiles")
            }
        }
    }
}
#endif
