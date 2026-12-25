import Foundation

/// How a recognized answer is compared with an accepted answer.
public enum AnswerMatching: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Same LaTeX after normalizing whitespace and formatting.
    case exact
    /// Mathematically equal, e.g. `\frac{1}{2}` and `0.5`, or `(x+1)^2` and `x^2+2x+1`.
    case equivalent
    /// Numerically within a tolerance.
    case tolerance

    public var id: Self { self }

    public var title: String {
        switch self {
        case .exact: "Exact"
        case .equivalent: "Equivalent"
        case .tolerance: "Within Tolerance"
        }
    }
}

/// How a set checks answers and turns time into a suggested rating.
public struct GradingSettings: Codable, Hashable, Sendable {
    /// Default comparison for answers that don't choose their own.
    public var matching: AnswerMatching
    /// Allowed difference when matching is `.tolerance`.
    public var tolerance: Double
    /// A correct answer under this many minutes is Easy.
    public var easyUnderMinutes: Int
    /// A correct answer under this many minutes is Good; slower is Hard.
    public var goodUnderMinutes: Int
    /// The timer pauses after this many minutes without Apple Pencil activity.
    public var idleTimeoutMinutes: Int

    public init(matching: AnswerMatching, tolerance: Double, easyUnderMinutes: Int,
                goodUnderMinutes: Int, idleTimeoutMinutes: Int) {
        self.matching = matching
        self.tolerance = tolerance
        self.easyUnderMinutes = easyUnderMinutes
        self.goodUnderMinutes = goodUnderMinutes
        self.idleTimeoutMinutes = idleTimeoutMinutes
    }

    public static let `default` = GradingSettings(
        matching: .equivalent,
        tolerance: 0.001,
        easyUnderMinutes: 2,
        goodUnderMinutes: 5,
        idleTimeoutMinutes: 3
    )

    /// The rating to suggest: Again if the answer was wrong; for a right answer, by
    /// time spent. `nil` when the answer wasn't checked (the user rates on their own).
    public func suggestedRating(correct: Bool?, activeTime: TimeInterval) -> Rating? {
        guard let correct else { return nil }
        guard correct else { return .again }
        if activeTime < TimeInterval(easyUnderMinutes * 60) { return .easy }
        if activeTime < TimeInterval(goodUnderMinutes * 60) { return .good }
        return .hard
    }
}

/// Time spent working on a card, not counting pauses: any gap between pencil activity
/// longer than the idle timeout counts as only the timeout.
public struct ActiveTimer: Sendable {
    public let idleTimeout: TimeInterval
    private var lastActivity: Date
    private var accumulated: TimeInterval = 0

    public init(start: Date, idleTimeout: TimeInterval) {
        self.idleTimeout = idleTimeout
        lastActivity = start
    }

    /// Records pencil activity (or any sign the user is working).
    public mutating func activity(at date: Date) {
        accumulated += min(max(date.timeIntervalSince(lastActivity), 0), idleTimeout)
        lastActivity = date
    }

    public func elapsed(at date: Date) -> TimeInterval {
        accumulated + min(max(date.timeIntervalSince(lastActivity), 0), idleTimeout)
    }

    /// Whether the timer is paused for lack of activity.
    public func isIdle(at date: Date) -> Bool {
        date.timeIntervalSince(lastActivity) > idleTimeout
    }
}
