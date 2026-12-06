import Foundation

/// How a repeat theme scored when it was picked: the five weighted parts
/// (0.25 / 0.20 / 0.20 / 0.20 / 0.15, spec 6.11) and their total. A frozen
/// theme's total is already halved.
public struct ThemeScore: Codable, Equatable, Sendable {
    public var days: Double
    public var span: Double
    public var recency: Double
    public var user: Double
    public var aesthetics: Double
    public var total: Double
    public var frozen: Bool

    public init(days: Double, span: Double, recency: Double, user: Double, aesthetics: Double,
                total: Double, frozen: Bool) {
        self.days = days
        self.span = span
        self.recency = recency
        self.user = user
        self.aesthetics = aesthetics
        self.total = total
        self.frozen = frozen
    }
}
