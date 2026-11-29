import Foundation

/// When each theme last failed its checks (`themes/tries.json`, theme id to
/// date). A missing or damaged file loads as empty.
public struct ThemeTryStore: Sendable {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public static var defaultFile: URL {
        PhotoTriggerPaths.root.appendingPathComponent("themes", isDirectory: true)
            .appendingPathComponent("tries.json")
    }

    public func load() -> [String: Date] {
        guard let data = try? Data(contentsOf: file),
              let value = try? TriggerMemory.decoder.decode([String: Date].self, from: data) else { return [:] }
        return value
    }

    /// Notes a failed try of theme `id` at `date`.
    public func record(_ id: String, at date: Date) throws {
        var tries = load()
        tries[id] = date
        try PhotoTriggerPaths.prepare(file.deletingLastPathComponent())
        try TriggerMemory.encoder.encode(tries).write(to: file, options: .atomic)
    }

    /// Deletes the file.
    public func clear() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }
}
