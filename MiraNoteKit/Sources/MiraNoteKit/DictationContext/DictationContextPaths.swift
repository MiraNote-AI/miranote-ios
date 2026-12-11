import Foundation

/// Where the per-user dictation context lives: one small JSON file each for
/// the lexicon and the correction list, under Application Support (excluded
/// from backup, matching `PhotoTrigger`'s caches) -- never synced, since
/// this data stays on the device under the same rule as the pages it is
/// built from.
enum DictationContextPaths {
    static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("DictationContext", isDirectory: true)
    }

    static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var marked = directory
        try marked.setResourceValues(values)
    }

    /// Moves a file that failed to decode aside instead of overwriting it
    /// silently, so a bad file is visible rather than just losing its data.
    static func setAside(_ file: URL) {
        let folder = file.deletingLastPathComponent()
        let name = "\(file.lastPathComponent).corrupt-\(Int(Date().timeIntervalSince1970 * 1000))"
        var target = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(name)-\(UUID().uuidString)")
        }
        try? FileManager.default.moveItem(at: file, to: target)
    }
}
