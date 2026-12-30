import Foundation

/// The cards to show in one study session, and which comes next.
///
/// Order: a learning card whose step is due comes first; then reviews due today and new
/// cards, mixed so new cards are spread through the reviews; then, when nothing else is
/// left, learning cards due within `learnAhead` are shown early rather than waited for.
public struct StudyQueue: Sendable {
    public struct Card: Hashable, Sendable {
        public var id: UUID
        /// Position in the set, for the order new cards are introduced.
        public var order: Int
        public var schedule: CardSchedule

        public init(id: UUID, order: Int, schedule: CardSchedule) {
            self.id = id
            self.order = order
            self.schedule = schedule
        }
    }

    /// What's left in the session, as shown above the card.
    public struct Counts: Hashable, Sendable {
        public var new: Int
        public var learning: Int
        public var review: Int

        public var total: Int { new + learning + review }

        public init(new: Int, learning: Int, review: Int) {
            self.new = new
            self.learning = learning
            self.review = review
        }
    }

    /// How early a learning card may be shown when nothing else is left.
    public static let learnAhead: TimeInterval = 20 * 60

    private var learning: [Card]
    private var reviews: [Card]
    private var newCards: [Card]
    /// Cards to show before anything else (an undone card).
    private var priority: [Card] = []
    private var shownSinceNew = 0
    private let today: StudyDay

    /// - Parameters:
    ///   - cards: The set's cards, without suspended ones.
    ///   - newDoneToday: New cards already introduced today (from the review log).
    ///   - reviewsDoneToday: Reviews already done today.
    public init(cards: [Card], settings: StudySettings, now: Date,
                newDoneToday: Int = 0, reviewsDoneToday: Int = 0, calendar: Calendar = .current) {
        let today = StudyDay(containing: now, calendar: calendar)
        self.today = today
        learning = cards.filter { $0.schedule.isLearning && $0.schedule.due < today.end }
            .sorted { $0.schedule.due < $1.schedule.due }
        reviews = Array(cards.filter { $0.schedule.phase == .review && $0.schedule.due < today.end }
            .sorted { ($0.schedule.due, $0.order) < ($1.schedule.due, $1.order) }
            .prefix(max(0, settings.reviewsPerDay - reviewsDoneToday)))
        newCards = Array(cards.filter { $0.schedule.phase == .new }
            .sorted { $0.order < $1.order }
            .prefix(max(0, settings.newCardsPerDay - newDoneToday)))
    }

    /// Several sets' queues as one session, each set's daily limits already applied:
    /// learning and reviews by when they're due, and new cards taking turns by their
    /// place in their sets, so the sets are mixed (interleaved), not studied one after
    /// another.
    public static func combined(_ queues: [StudyQueue]) -> StudyQueue {
        guard var result = queues.first else {
            return StudyQueue(cards: [], settings: .default, now: .now)
        }
        guard queues.count > 1 else { return result }
        result.learning = queues.flatMap(\.learning).sorted { $0.schedule.due < $1.schedule.due }
        let today = result.today
        result.reviews = queues.flatMap(\.reviews).sorted {
            (today.days(until: $0.schedule.due), $0.order) < (today.days(until: $1.schedule.due), $1.order)
        }
        // Each set's new cards in their order, then dealt round-robin.
        var dealt: [Card] = []
        let lists = queues.map(\.newCards)
        for index in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where index < list.count { dealt.append(list[index]) }
        }
        result.newCards = dealt
        return result
    }

    public var counts: Counts {
        let priorityNew = priority.count { $0.schedule.phase == .new }
        let priorityReview = priority.count { $0.schedule.phase == .review }
        return Counts(new: newCards.count + priorityNew,
                      learning: learning.count + priority.count - priorityNew - priorityReview,
                      review: reviews.count + priorityReview)
    }

    public var isEmpty: Bool { counts.total == 0 }

    /// The card to show now, or `nil` if the only cards left are learning cards due later
    /// (see `nextLearning`) or the queue is empty.
    public func next(now: Date) -> Card? {
        if let card = priority.first { return card }
        if let card = learning.first, card.schedule.due <= now { return card }
        if let card = nextMain() { return card }
        if let card = learning.first, card.schedule.due <= now.addingTimeInterval(Self.learnAhead) { return card }
        return nil
    }

    /// The learning card due soonest, to show early ("study ahead") or to wait for.
    public var nextLearning: Card? { learning.first }

    /// Removes a card that was just rated, and puts it back in learning if its next step
    /// is still today.
    public mutating func answered(_ id: UUID, now updated: CardSchedule) {
        guard let card = remove(id) else { return }
        if card.schedule.phase == .new { shownSinceNew = 0 } else { shownSinceNew += 1 }
        if updated.isLearning && updated.due < today.end {
            var next = card
            next.schedule = updated
            learning.append(next)
            learning.sort { $0.schedule.due < $1.schedule.due }
        }
    }

    /// Shows this card next (after undoing its rating).
    public mutating func putBack(_ card: Card) {
        _ = remove(card.id)
        priority.insert(card, at: 0)
    }

    // MARK: - Private

    /// The next review or new card, spreading new cards evenly through the reviews.
    private func nextMain() -> Card? {
        guard let review = reviews.first else { return newCards.first }
        guard let new = newCards.first else { return review }
        let spacing = max(1, reviews.count / (newCards.count + 1))
        return shownSinceNew >= spacing ? new : review
    }

    private mutating func remove(_ id: UUID) -> Card? {
        for keyPath in [\StudyQueue.priority, \.learning, \.reviews, \.newCards] {
            if let index = self[keyPath: keyPath].firstIndex(where: { $0.id == id }) {
                return self[keyPath: keyPath].remove(at: index)
            }
        }
        return nil
    }
}
