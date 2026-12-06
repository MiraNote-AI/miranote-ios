import Foundation

/// The repeat-theme numbers the debug page can change. Each is a count of
/// days, except `rotationN` (every Nth push is a repeat push).
public struct RepeatTuning: Codable, Equatable, Sendable {
    /// A pushed theme rests this long (H1).
    public var cooldownDays: Int
    /// Each further push of the same theme adds this many days of rest (H1).
    public var stepDays: Int
    /// A pushed theme's siblings rest this long (H2).
    public var siblingDays: Int
    /// Every Nth push is a repeat push (J1).
    public var rotationN: Int
    /// A theme that failed its checks waits this long before the next try.
    public var tryCooldownDays: Int

    public static let standard = RepeatTuning(cooldownDays: 60, stepDays: 20, siblingDays: 30,
                                              rotationN: 3, tryCooldownDays: 7)

    public init(cooldownDays: Int, stepDays: Int, siblingDays: Int, rotationN: Int, tryCooldownDays: Int) {
        self.cooldownDays = cooldownDays
        self.stepDays = stepDays
        self.siblingDays = siblingDays
        self.rotationN = rotationN
        self.tryCooldownDays = tryCooldownDays
    }

    // A field missing from the file keeps its standard value; below 1 clamps to 1.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let std = Self.standard
        cooldownDays = max(1, try box.decodeIfPresent(Int.self, forKey: .cooldownDays) ?? std.cooldownDays)
        stepDays = max(1, try box.decodeIfPresent(Int.self, forKey: .stepDays) ?? std.stepDays)
        siblingDays = max(1, try box.decodeIfPresent(Int.self, forKey: .siblingDays) ?? std.siblingDays)
        rotationN = max(1, try box.decodeIfPresent(Int.self, forKey: .rotationN) ?? std.rotationN)
        tryCooldownDays = max(1, try box.decodeIfPresent(Int.self, forKey: .tryCooldownDays) ?? std.tryCooldownDays)
    }
}

/// The tuning as one JSON file (`PhotoTrigger/repeat-tuning.json`). A
/// missing or damaged file loads as `.standard`.
public struct RepeatTuningStore: Sendable {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public static var defaultFile: URL {
        PhotoTriggerPaths.root.appendingPathComponent("repeat-tuning.json")
    }

    public func load() -> RepeatTuning {
        guard let data = try? Data(contentsOf: file),
              let value = try? JSONDecoder().decode(RepeatTuning.self, from: data) else {
            return .standard
        }
        return value
    }

    public func save(_ tuning: RepeatTuning) throws {
        try PhotoTriggerPaths.prepare(file.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(tuning).write(to: file, options: .atomic)
    }

    /// Deletes the file (back to standard).
    public func reset() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }
}
