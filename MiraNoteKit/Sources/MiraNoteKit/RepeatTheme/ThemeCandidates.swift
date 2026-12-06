import Foundation

/// One repeat theme that may be pushed tonight.
public struct ThemeCandidate: Equatable, Sendable {
    public let row: ThemeRow
    /// Members still in the library, minus the photos of standing repeat pushes (delivered or scheduled).
    public let photos: [String]
    public let days: Int
    public let score: ThemeScore

    public init(row: ThemeRow, photos: [String], days: Int, score: ThemeScore) {
        self.row = row
        self.photos = photos
        self.days = days
        self.score = score
    }
}

/// Which repeat themes can be pushed for a night, best first (spec G1-G5, I1).
enum ThemeCandidates {
    /// A people / animal pile older than this (days) is a stale companion.
    static let staleDays = 60
    /// Photos that share more than 3/10 of the smaller list overlap.
    static let overlapNumerator = 3
    static let overlapDenominator = 10

    // swiftlint:disable function_parameter_count
    /// - Parameters:
    ///   - occupied: the photos of standing (not debug, not removed) repeat rows.
    ///   - excluded: theme ids that cooldowns rule out.
    ///   - everPushed: theme ids that have a standing repeat push in the ledger.
    static func ranked(rows: [ThemeRow], records: [String: ThemePhoto], library: [String: LibraryAsset],
                       occupied: Set<String>, excluded: Set<String>, everPushed: Set<String>, at slot: Date,
                       calendar: Calendar) -> [ThemeCandidate] {
        let byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var eligible: [ThemeCandidate] = []
        for row in rows where isOpen(row, byId: byId, excluded: excluded) {
            let photos = row.members.filter { records[$0] != nil && library[$0] != nil && !occupied.contains($0) }
            let days = Set(photos.compactMap { records[$0]?.takenAt }
                .map { PushPhotoPicker.day($0, calendar: calendar) })
            guard days.count >= RoundTwo.minDays,
                  !isStaleCompanion(photos: photos, records: records, at: slot, calendar: calendar) else { continue }
            let score = score(photos: photos, records: records, library: library, frozen: row.status == .frozen,
                              at: slot, calendar: calendar)
            eligible.append(ThemeCandidate(row: row, photos: photos, days: days.count, score: score))
        }

        let parentsWithSmall = Set(eligible.filter { $0.row.kind == .small }.compactMap(\.row.parentId))
        let sorted = eligible
            .filter { $0.row.kind == .small || !parentsWithSmall.contains($0.row.id) }
            .sorted {
                if $0.score.total != $1.score.total { return $0.score.total > $1.score.total }
                if $0.days != $1.days { return $0.days > $1.days }
                return $0.row.id < $1.row.id
            }

        var kept: [ThemeCandidate] = []
        for candidate in sorted {
            let clash = kept.contains { other in
                guard !everPushed.contains(candidate.row.id), !everPushed.contains(other.row.id) else { return false }
                let shared = Set(candidate.photos).intersection(other.photos).count
                let smaller = min(candidate.photos.count, other.photos.count)
                // shared / smaller > 3/10, in integers.
                return smaller > 0 && shared * overlapDenominator > smaller * overlapNumerator
            }
            if !clash { kept.append(candidate) }
        }
        return kept
    }

    // swiftlint:enable function_parameter_count

    /// Rule 1: status, name, parent and cooldown.
    private static func isOpen(_ row: ThemeRow, byId: [String: ThemeRow], excluded: Set<String>) -> Bool {
        switch row.status {
        case .blocked, .sensitive, .retired: return false
        case .active, .frozen: break
        }
        guard !row.name.isEmpty, !excluded.contains(row.id) else { return false }
        if row.kind == .small, let parent = row.parentId.flatMap({ byId[$0] }),
           parent.status == .blocked || parent.status == .sensitive {
            return false
        }
        return true
    }

    // swiftlint:disable function_parameter_count
    /// The five weighted parts of the score; a frozen theme's total is halved.
    static func score(photos: [String], records: [String: ThemePhoto], library: [String: LibraryAsset],
                      frozen: Bool, at slot: Date, calendar: Calendar) -> ThemeScore {
        let taken = photos.compactMap { records[$0]?.takenAt }
        let dayCount = Set(taken.map { PushPhotoPicker.day($0, calendar: calendar) }).count
        let spanDays = (taken.min().flatMap { first in
            taken.max().map { wholeDays(from: first, to: $0, calendar: calendar) }
        }) ?? 0
        let recency: Double
        if let newest = taken.max() {
            let age = Double(wholeDays(from: newest, to: slot, calendar: calendar))
            recency = age <= 14 ? 1 : max(0.2, 1 - 0.8 * (age - 14) / 106)
        } else {
            recency = 0.2
        }
        let marked = photos.filter { library[$0].map { $0.isFavorite || $0.isEdited } ?? false }.count
        let aesthetics = photos.isEmpty ? 0.5 : photos.map { records[$0]?.aesthetics ?? 0.5 }
            .reduce(0, +) / Double(photos.count)

        let daysPart = min(Double(dayCount) / 20, 1) * 0.25
        let spanPart = min(Double(spanDays) / 90, 1) * 0.20
        let recencyPart = recency * 0.20
        let userPart = min(Double(marked) / 3, 1) * 0.20
        let aestheticsPart = aesthetics * 0.15
        let sum = daysPart + spanPart + recencyPart + userPart + aestheticsPart
        return ThemeScore(days: daysPart, span: spanPart, recency: recencyPart, user: userPart,
                          aesthetics: aestheticsPart, total: frozen ? sum * 0.5 : sum, frozen: frozen)
    }

    // swiftlint:enable function_parameter_count

    /// Over half of `photos` show a person or an animal (a face, or a people / animal label at
    /// `PileSplits.presentConfidence`) and the newest photo is over 60 days before `slot`.
    static func isStaleCompanion(photos: [String], records: [String: ThemePhoto], at slot: Date,
                                 calendar: Calendar = .current) -> Bool {
        let found = photos.compactMap { records[$0] }
        guard !found.isEmpty, let newest = found.map(\.takenAt).max(),
              wholeDays(from: newest, to: slot, calendar: calendar) > staleDays else { return false }
        let companions = found.filter { photo in
            guard photo.faces == 0 else { return true }
            let present = photo.labels.filter { $0.confidence >= PileSplits.presentConfidence }.map(\.id)
            let categories = BroadCategory.from(labels: present)
            return categories.contains(.people) || categories.contains(.animal)
        }
        return companions.count * 2 > found.count
    }

    /// Calendar days from `from` to `to` (negative when `to` is earlier).
    private static func wholeDays(from: Date, to: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }
}
