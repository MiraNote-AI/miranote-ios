import Foundation

/// One remembered term: how often it has shown up in saved pages and when
/// it last did, which together decide whether it makes the top 500 sent
/// with each dictation request.
public struct LexiconEntry: Codable, Equatable, Sendable {
    public var text: String
    public var count: Int
    public var lastSeen: Date

    public init(text: String, count: Int, lastSeen: Date) {
        self.text = text
        self.count = count
        self.lastSeen = lastSeen
    }
}

/// The on-device term lexicon: named entities and Latin code-switch terms
/// pulled from the user's own saved pages. Persisted as one small JSON file
/// under Application Support, like `PhotoTrigger`'s caches; never synced.
public struct LexiconStore: Sendable {
    public static let capacity = TranscriptionContext.maxHotwords

    private let file: URL

    public init(file: URL = LexiconStore.defaultFile) {
        self.file = file
    }

    public static var defaultFile: URL {
        DictationContextPaths.root.appendingPathComponent("lexicon.json")
    }

    public func load() -> [LexiconEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        guard let entries = try? JSONDecoder().decode([LexiconEntry].self, from: data) else {
            DictationContextPaths.setAside(file)
            return []
        }
        return entries
    }

    public func save(_ entries: [LexiconEntry]) throws {
        try DictationContextPaths.prepare(file.deletingLastPathComponent())
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }

    /// Bumps `terms`' count and recency in `entries` (adding any new one),
    /// then keeps only the top `capacity` by score, most important first.
    public static func merging(
        _ terms: [String], into entries: [LexiconEntry], at now: Date = .now
    ) -> [LexiconEntry] {
        var byKey = Dictionary(uniqueKeysWithValues: entries.map { ($0.text.lowercased(), $0) })
        for term in terms {
            let key = term.lowercased()
            if var existing = byKey[key] {
                existing.count += 1
                existing.lastSeen = now
                byKey[key] = existing
            } else {
                byKey[key] = LexiconEntry(text: term, count: 1, lastSeen: now)
            }
        }
        let ranked = byKey.values.sorted { lhs, rhs in
            let left = score(lhs, at: now), right = score(rhs, at: now)
            if left != right { return left > right }
            return lhs.text.lowercased() < rhs.text.lowercased()
        }
        return Array(ranked.prefix(capacity))
    }

    /// Frequency dominates; recency only breaks near ties, so a brand-new
    /// single mention cannot outrank a term seen 20 times just because it
    /// is more recent.
    static func score(_ entry: LexiconEntry, at now: Date) -> Double {
        let days = max(0, now.timeIntervalSince(entry.lastSeen) / 86400)
        let recency = 1.0 / (1.0 + days / 30.0)
        return Double(entry.count) + recency
    }
}
