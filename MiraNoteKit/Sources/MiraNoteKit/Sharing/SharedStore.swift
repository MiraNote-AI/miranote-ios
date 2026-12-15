import Foundation

/// The shared store's files (design.md 4.4):
///
///     Documents/Shared/shared.json     the `SharedLibrary`
///     Documents/Shared/media/          <asset_id>.<ext>, downloaded or to upload
///
/// `media/` is excluded from iCloud backup: the server holds those files,
/// and they would eat the writer's iCloud space. `shared.json` is backed
/// up: it is small and keeps the outbox and the origins. The journal's
/// files are never read or written here.
@MainActor
public final class SharedStore {
    public let directory: URL
    /// A file that is there but did not read: kept aside, and while it
    /// could not be moved, nothing is written over it.
    private var mustNotWrite = false

    public init(directory: URL = SharedStore.defaultDirectory) {
        self.directory = directory
    }

    public nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shared", isDirectory: true)
    }

    /// Where `ImageFileStore` and `SoundFileStore` look after their own folder.
    public nonisolated static var defaultMediaDirectory: URL {
        defaultDirectory.appendingPathComponent("media", isDirectory: true)
    }

    public var fileURL: URL { directory.appendingPathComponent("shared.json") }
    public var mediaDirectory: URL { directory.appendingPathComponent("media", isDirectory: true) }

    /// The library; empty when there is none yet. A file that is there but
    /// does not read (damage, or a later build's format) is moved aside as
    /// `shared.unreadable-<time>.json`, never written over, as
    /// `FileCollectionStore` does with the journal.
    public func load() -> SharedLibrary {
        mustNotWrite = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return SharedLibrary() }
        if let data = try? Data(contentsOf: fileURL),
           let library = try? JSONDecoder().decode(SharedLibrary.self, from: data) {
            return library
        }
        let aside = directory.appendingPathComponent("shared.unreadable-\(Int(Date().timeIntervalSince1970)).json")
        let fileManager = FileManager.default
        if (try? fileManager.moveItem(at: fileURL, to: aside)) == nil,
           (try? fileManager.copyItem(at: fileURL, to: aside)) == nil {
            mustNotWrite = true
        }
        return SharedLibrary()
    }

    public func save(_ library: SharedLibrary) {
        guard !mustNotWrite, let data = try? JSONEncoder().encode(library) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Writes a file into `media/`, creating the folder excluded from backup.
    public func saveMedia(_ data: Data, fileName: String) throws {
        try prepareMediaDirectory()
        try data.write(to: mediaURL(fileName), options: .atomic)
    }

    public func mediaURL(_ fileName: String) -> URL {
        mediaDirectory.appendingPathComponent(fileName)
    }

    public func hasMedia(_ fileName: String) -> Bool {
        !fileName.isEmpty && FileManager.default.fileExists(atPath: mediaURL(fileName).path)
    }

    public func deleteMedia(_ fileName: String) {
        guard !fileName.isEmpty else { return }
        try? FileManager.default.removeItem(at: mediaURL(fileName))
    }

    /// Sign-out and Delete account (design.md 4.4): `Documents/Shared/`
    /// goes, outbox and set-aside files with it. The journal is not here.
    public func wipe() {
        // Only ever a folder named Shared: never the Documents folder.
        guard directory.lastPathComponent == "Shared" else { return }
        try? FileManager.default.removeItem(at: directory)
        mustNotWrite = false
    }

    private func prepareMediaDirectory() throws {
        try Self.prepareMediaDirectory(mediaDirectory)
    }

    /// Creates `media/` excluded from backup; the page copier writes there
    /// off the main actor too.
    nonisolated static func prepareMediaDirectory(_ directory: URL) throws {
        var media = directory
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try media.setResourceValues(values)
    }
}
