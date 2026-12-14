import Foundation

/// Stores picked and generated images as files so `ImageRef.fileName` stays a
/// lightweight reference inside the persisted memory JSON (same shape as
/// SoundFileStore).
public struct ImageFileStore: Sendable {
    private let directory: URL
    /// Read only: shared pages' files (`Documents/Shared/media`, ios #316),
    /// found here so the editor and the renderers need no second store.
    private let sharedMedia: URL?

    /// Defaults to Documents/MiraNoteImages, then Documents/Shared/media; tests
    /// pass a temp directory, and a shared folder only if they want one.
    public init(directory: URL? = nil, sharedMedia: URL? = nil) {
        if let directory {
            self.directory = directory
            self.sharedMedia = sharedMedia
        } else {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            self.directory = documents.appendingPathComponent("MiraNoteImages", isDirectory: true)
            self.sharedMedia = sharedMedia ?? SharedStore.defaultMediaDirectory
        }
    }

    /// Writes the image bytes and returns the file name to keep on the ref.
    @discardableResult
    public func save(_ data: Data, id: UUID) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = "\(id.uuidString).png"
        try data.write(to: directory.appendingPathComponent(fileName))
        return fileName
    }

    /// The file in this store's folder, else in shared media; a name in
    /// neither is this folder's (where a save would put it). A journal file
    /// wins over a shared one of the same name.
    public func url(forFileName fileName: String) -> URL {
        let own = directory.appendingPathComponent(fileName)
        guard let sharedMedia, !fileName.isEmpty,
              !FileManager.default.fileExists(atPath: own.path) else { return own }
        let shared = sharedMedia.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: shared.path) ? shared : own
    }

    public func data(forFileName fileName: String) -> Data? {
        guard !fileName.isEmpty else { return nil }
        return try? Data(contentsOf: url(forFileName: fileName))
    }

    public func exists(fileName: String) -> Bool {
        !fileName.isEmpty && FileManager.default.fileExists(atPath: url(forFileName: fileName).path)
    }

    /// Only ever this store's folder: the journal never deletes a shared file.
    public func delete(fileName: String) {
        guard !fileName.isEmpty else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
    }
}
