import Foundation

/// Both texts the server returns for one dictation: `raw` is the verbatim
/// transcript, `clean` the same words with fillers and stutter repeats
/// removed (nil when the engine gave none), and `shown` the one inserted.
public struct DictatedTranscript: Equatable, Sendable {
    public var raw: String
    public var clean: String
    public var shown: String

    var shownIsClean: Bool { shown == clean }
    var other: String { shownIsClean ? raw : clean }
}

/// Whether this writer wants the verbatim transcript rather than the
/// cleaned one, learned from how they edit dictated text. Each dictation
/// whose two texts differ casts one vote once its editing session ends: an
/// edit toward the version not shown (re-adding a removed filler, or
/// deleting one) votes for that version, anything else -- no edit
/// included -- for the one shown. Raw wins at 3 of the last 5 votes: a
/// majority of a short window, so one stray edit never flips it, a habit
/// does within a few dictations, and it flips back the same way.
public struct DictationStyle: Codable, Equatable, Sendable {
    public static let window = 5
    public static let threshold = 3

    /// Most recent last; true means "wanted raw".
    public var votes: [Bool] = []

    public init(votes: [Bool] = []) { self.votes = votes }

    public var prefersRaw: Bool { votes.filter { $0 }.count >= Self.threshold }

    public func recording(wantsRaw: Bool) -> DictationStyle {
        DictationStyle(votes: Array((votes + [wantsRaw]).suffix(Self.window)))
    }

    /// The text to insert for a transcript with these two versions.
    public func choose(raw: String, clean: String?) -> String {
        guard let clean, !clean.isEmpty else { return raw }
        return prefersRaw ? raw : clean
    }

    /// The vote one edit casts, and the text a correction should be diffed
    /// against: `baseline` is the block right after `transcript.shown`
    /// landed in it, `edited` the block once the session ended. When the
    /// edit went toward the other version, the diff runs against the
    /// block as if that version had landed, so re-adding a filler never
    /// ends up inside a learned correction. Nil when the shown words are
    /// no longer findable in the baseline.
    static func review(
        baseline: String, edited: String, transcript: DictatedTranscript
    ) -> (wantsRaw: Bool, diffBase: String)? {
        let shown = transcript.shown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shown.isEmpty, let range = baseline.range(of: shown, options: .backwards) else { return nil }
        let other = transcript.other.trimmingCharacters(in: .whitespacesAndNewlines)
        let alternative = baseline.replacingCharacters(in: range, with: other)
        let toward = distance(edited, alternative) < distance(edited, baseline)
        return (toward == transcript.shownIsClean, toward ? alternative : baseline)
    }

    /// Character edit distance, over only the part the two strings do not
    /// share at either end -- the rest of the block is identical.
    static func distance(_ lhs: String, _ rhs: String) -> Int {
        var left = Array(lhs)[...], right = Array(rhs)[...]
        while let first = left.first, first == right.first { left = left.dropFirst(); right = right.dropFirst() }
        while let last = left.last, last == right.last { left = left.dropLast(); right = right.dropLast() }
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }
        var previous = Array(0...right.count)
        for (row, leftChar) in left.enumerated() {
            var current = [row + 1] + Array(repeating: 0, count: right.count)
            for (col, rightChar) in right.enumerated() {
                current[col + 1] = min(
                    previous[col + 1] + 1, current[col] + 1, previous[col] + (leftChar == rightChar ? 0 : 1)
                )
            }
            previous = current
        }
        return previous[right.count]
    }
}

/// `DictationStyle` on disk, next to the lexicon and corrections; never
/// synced.
public struct DictationStyleStore: Sendable {
    private let file: URL

    public init(file: URL = DictationStyleStore.defaultFile) {
        self.file = file
    }

    public static var defaultFile: URL {
        DictationContextPaths.root.appendingPathComponent("style.json")
    }

    public func load() -> DictationStyle {
        guard let data = try? Data(contentsOf: file) else { return DictationStyle() }
        guard let style = try? JSONDecoder().decode(DictationStyle.self, from: data) else {
            DictationContextPaths.setAside(file)
            return DictationStyle()
        }
        return style
    }

    public func save(_ style: DictationStyle) throws {
        try DictationContextPaths.prepare(file.deletingLastPathComponent())
        try JSONEncoder().encode(style).write(to: file, options: .atomic)
    }
}
