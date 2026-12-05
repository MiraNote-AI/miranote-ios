import Foundation

/// What one planned night turned into, for the rotation count.
public enum NightMode: Equatable, Sendable { case life, repeatTheme, empty }

/// The repeat-theme rotation (J1, J2): after `n` life pushes since the last
/// repeat push, the next night is a repeat turn. A turn that could not be
/// filled stays owed. Built once per scheduling run from the ledger, then
/// walked night by night with `record(_:)`.
public struct RepeatRotation: Equatable, Sendable {
    /// Life pushes since the last repeat push, in delivery order.
    public private(set) var lifeSinceRepeat: Int
    // swiftlint:disable:next identifier_name
    public let n: Int

    /// `pendingBefore`: the run's first planned night. Pushes still
    /// scheduled (`LedgerEntry.isActive`) for a time before it, such as
    /// tonight's push inside `PushSlots.leadTime` or one whose time passed
    /// before a run settled it, count as delivered, after the delivered
    /// rows, in scheduled order. Nil counts delivered rows only.
    public init(ledger: [LedgerEntry], n count: Int, pendingBefore firstNight: Date? = nil) {
        self.n = max(1, count)
        let delivered = ledger
            .filter {
                $0.deliveredAt != nil && !$0.isDebug && $0.removedAt == nil && $0.removedReason == nil
                    && $0.notDeliveredReason == nil
            }
            .sorted {
                let (first, second) = ($0.deliveredAt ?? .distantPast, $1.deliveredAt ?? .distantPast)
                if first != second { return first < second }
                if $0.scheduledFor != $1.scheduledFor { return $0.scheduledFor < $1.scheduledFor }
                return $0.pushId < $1.pushId
            }
        let pending = firstNight.map { night in
            ledger.filter { $0.isActive && $0.scheduledFor < night }
                .sorted { ($0.scheduledFor, $0.pushId) < ($1.scheduledFor, $1.pushId) }
        } ?? []
        let counted = delivered + pending
        let lastRepeat = counted.lastIndex { $0.isRepeat }
        lifeSinceRepeat = counted.suffix(from: lastRepeat.map { $0 + 1 } ?? 0).count
    }

    public var isRepeatTurn: Bool { lifeSinceRepeat >= n }

    public mutating func record(_ mode: NightMode) {
        switch mode {
        case .life: lifeSinceRepeat += 1
        case .repeatTheme: lifeSinceRepeat = 0
        case .empty: break
        }
    }
}
