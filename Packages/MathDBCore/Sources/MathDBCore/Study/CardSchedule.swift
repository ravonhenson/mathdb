import Foundation

/// How well a card was remembered, as the user rates it after seeing the answer.
public enum Rating: Int, CaseIterable, Codable, Sendable, Comparable {
    /// Forgotten, or answered wrong.
    case again = 1
    /// Remembered with serious difficulty.
    case hard = 2
    /// Remembered.
    case good = 3
    /// Remembered without effort.
    case easy = 4

    public static func < (lhs: Rating, rhs: Rating) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .again: "Again"
        case .hard: "Hard"
        case .good: "Good"
        case .easy: "Easy"
        }
    }
}

/// Where a card is in its life, and when it's next due. Stored with each card.
///
/// `stability` and `difficulty` are FSRS's memory model: stability is the number of
/// days until the chance of remembering falls to 90%; difficulty runs from 1 to 10.
public struct CardSchedule: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable {
        /// Never studied.
        case new
        /// Being learned: shown again after short steps (minutes) until it graduates.
        case learning
        /// Graduated: shown after intervals of days.
        case review
        /// Forgotten after graduating: short steps again, then back to review.
        case relearning
    }

    public var phase: Phase
    /// Index into the learning or relearning steps.
    public var step: Int
    public var stability: Double
    public var difficulty: Double
    public var due: Date
    public var lastReview: Date?
    /// Times rated.
    public var reps: Int
    /// Times forgotten after graduating.
    public var lapses: Int

    public init(phase: Phase = .new, step: Int = 0, stability: Double = 0, difficulty: Double = 0,
                due: Date = .distantPast, lastReview: Date? = nil, reps: Int = 0, lapses: Int = 0) {
        self.phase = phase
        self.step = step
        self.stability = stability
        self.difficulty = difficulty
        self.due = due
        self.lastReview = lastReview
        self.reps = reps
        self.lapses = lapses
    }

    /// A card that has never been studied.
    public static let new = CardSchedule()

    public var isLearning: Bool { phase == .learning || phase == .relearning }
}

/// A set's study options: daily limits, steps, and how much forgetting to accept.
public struct StudySettings: Codable, Hashable, Sendable {
    /// New cards introduced per study day.
    public var newCardsPerDay: Int
    /// Reviews shown per study day.
    public var reviewsPerDay: Int
    /// The chance of remembering a card when it comes due, 0.7–0.97. Higher means
    /// more frequent reviews.
    public var desiredRetention: Double
    /// Minutes between showings of a new card before it graduates.
    public var learningSteps: [Int]
    /// Minutes between showings of a forgotten card before it returns to review.
    public var relearningSteps: [Int]
    /// The longest interval, in days.
    public var maximumInterval: Int

    public init(newCardsPerDay: Int = 20, reviewsPerDay: Int = 200, desiredRetention: Double = 0.9,
                learningSteps: [Int] = [1, 10], relearningSteps: [Int] = [10], maximumInterval: Int = 36_500) {
        self.newCardsPerDay = newCardsPerDay
        self.reviewsPerDay = reviewsPerDay
        self.desiredRetention = desiredRetention
        self.learningSteps = learningSteps
        self.relearningSteps = relearningSteps
        self.maximumInterval = maximumInterval
    }

    public static let `default` = StudySettings()
}
