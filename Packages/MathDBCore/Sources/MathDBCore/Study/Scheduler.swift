import Foundation

/// Decides when a card is next shown, for each rating the user could give.
///
/// New and forgotten cards go through short steps (minutes) before graduating to
/// intervals of days; FSRS's memory model sets those intervals so the card comes back
/// when the chance of remembering has fallen to the set's desired retention.
public struct Scheduler: Sendable {
    public var settings: StudySettings
    public var fsrs: FSRS
    public var calendar: Calendar

    public init(settings: StudySettings = .default, fsrs: FSRS = FSRS(), calendar: Calendar = .current) {
        self.settings = settings
        self.fsrs = fsrs
        self.calendar = calendar
    }

    /// How long until a card is shown again.
    public enum Interval: Hashable, Sendable {
        case minutes(Int)
        case days(Int)

        /// A short label for a rating button: "1m", "10m", "3d", "2.1mo", "1.5y".
        public var label: String {
            switch self {
            case .minutes(let minutes) where minutes < 60:
                return "\(max(minutes, 1))m"
            case .minutes(let minutes):
                return Self.decimal(Double(minutes) / 60, unit: "h")
            case .days(let days) where days < 30:
                return "\(days)d"
            case .days(let days) where days < 365:
                return Self.decimal(Double(days) / 30.4, unit: "mo")
            case .days(let days):
                return Self.decimal(Double(days) / 365, unit: "y")
            }
        }

        private static func decimal(_ value: Double, unit: String) -> String {
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded() ? "\(Int(rounded))\(unit)" : "\(rounded)\(unit)"
        }
    }

    public struct Outcome: Hashable, Sendable {
        public var schedule: CardSchedule
        public var interval: Interval
    }

    /// The card after the given rating.
    public func next(_ card: CardSchedule, rating: Rating, now: Date) -> Outcome {
        outcomes(for: card, now: now)[rating]!
    }

    /// The card after each possible rating, for labeling the rating buttons.
    public func outcomes(for card: CardSchedule, now: Date) -> [Rating: Outcome] {
        let today = StudyDay(containing: now, calendar: calendar)
        var outcomes: [Rating: Outcome] = [:]

        switch card.phase {
        case .new:
            for rating in Rating.allCases {
                var updated = card
                updated.stability = fsrs.initialStability(rating)
                updated.difficulty = fsrs.initialDifficulty(rating)
                updated.phase = .learning
                updated.step = 0
                outcomes[rating] = stepOutcome(updated, rating: rating, steps: settings.learningSteps,
                                               now: now, today: today)
            }
            orderGraduatingIntervals(&outcomes, today: today)

        case .learning, .relearning:
            let steps = card.phase == .learning ? settings.learningSteps : settings.relearningSteps
            for rating in Rating.allCases {
                let updated = updatingMemory(card, rating: rating, now: now)
                outcomes[rating] = stepOutcome(updated, rating: rating, steps: steps, now: now, today: today)
            }
            orderGraduatingIntervals(&outcomes, today: today)

        case .review:
            for rating in Rating.allCases {
                var updated = updatingMemory(card, rating: rating, now: now)
                if rating == .again {
                    updated.lapses += 1
                    if let first = settings.relearningSteps.first {
                        updated.phase = .relearning
                        updated.step = 0
                        updated.due = now.addingTimeInterval(TimeInterval(first * 60))
                        outcomes[rating] = Outcome(schedule: updated, interval: .minutes(first))
                        continue
                    }
                }
                outcomes[rating] = graduate(updated, today: today)
            }
            // Keep the buttons in order: Hard ≤ Good < Easy.
            orderReviewIntervals(&outcomes, today: today)
        }

        for rating in Rating.allCases {
            outcomes[rating]!.schedule.reps = card.reps + 1
            outcomes[rating]!.schedule.lastReview = now
        }
        return outcomes
    }

    // MARK: - Steps

    /// The outcome for a card in (or entering) learning or relearning steps.
    private func stepOutcome(_ card: CardSchedule, rating: Rating, steps: [Int],
                             now: Date, today: StudyDay) -> Outcome {
        guard !steps.isEmpty else { return graduate(card, today: today) }
        let current = min(card.step, steps.count - 1)

        func stay(at step: Int, minutes: Int) -> Outcome {
            var updated = card
            updated.step = step
            updated.due = now.addingTimeInterval(TimeInterval(minutes * 60))
            return Outcome(schedule: updated, interval: .minutes(minutes))
        }

        switch rating {
        case .again:
            return stay(at: 0, minutes: steps[0])
        case .hard:
            // On the first step, halfway to the second; later, repeat the current step.
            if current == 0 {
                let minutes = steps.count >= 2 ? (steps[0] + steps[1]) / 2 : min(steps[0] * 3 / 2, steps[0] + 1440)
                return stay(at: 0, minutes: max(minutes, steps[0]))
            }
            return stay(at: current, minutes: steps[current])
        case .good:
            let next = current + 1
            if next < steps.count { return stay(at: next, minutes: steps[next]) }
            return graduate(card, today: today)
        case .easy:
            return graduate(card, today: today)
        }
    }

    // MARK: - Graduating

    private func reviewDays(stability: Double) -> Int {
        let days = fsrs.interval(stability: stability, retention: settings.desiredRetention).rounded()
        return Int(min(max(days, 1), Double(settings.maximumInterval)))
    }

    private func graduate(_ card: CardSchedule, today: StudyDay, days: Int? = nil) -> Outcome {
        let days = min(max(days ?? reviewDays(stability: card.stability), 1), settings.maximumInterval)
        var updated = card
        updated.phase = .review
        updated.step = 0
        updated.due = today.adding(days: days, calendar: calendar).start
        return Outcome(schedule: updated, interval: .days(days))
    }

    /// In steps, Easy must wait longer than Good when Good also graduates.
    private func orderGraduatingIntervals(_ outcomes: inout [Rating: Outcome], today: StudyDay) {
        guard case .days(let good)? = outcomes[.good]?.interval,
              case .days(let easy)? = outcomes[.easy]?.interval, easy <= good else { return }
        outcomes[.easy] = graduate(outcomes[.easy]!.schedule, today: today, days: good + 1)
    }

    private func orderReviewIntervals(_ outcomes: inout [Rating: Outcome], today: StudyDay) {
        func days(_ rating: Rating) -> Int? {
            if case .days(let days)? = outcomes[rating]?.interval { days } else { nil }
        }
        func set(_ rating: Rating, _ newDays: Int) {
            outcomes[rating] = graduate(outcomes[rating]!.schedule, today: today, days: newDays)
        }
        guard var hard = days(.hard), var good = days(.good), var easy = days(.easy) else { return }
        hard = min(hard, good)
        good = max(good, hard + 1)
        easy = max(easy, good + 1)
        set(.hard, hard)
        set(.good, good)
        set(.easy, easy)
    }

    // MARK: - Memory

    /// Stability and difficulty after a rating, for a card that has been seen before.
    private func updatingMemory(_ card: CardSchedule, rating: Rating, now: Date) -> CardSchedule {
        var updated = card
        let elapsed = card.lastReview.map { StudyDay(containing: $0, calendar: calendar).days(until: now, calendar: calendar) } ?? 0
        if elapsed < 1 {
            updated.stability = fsrs.shortTermStability(card.stability, rating)
        } else {
            let retrievability = fsrs.retrievability(days: Double(elapsed), stability: card.stability)
            updated.stability = rating == .again
                ? fsrs.forgetStability(difficulty: card.difficulty, stability: card.stability,
                                       retrievability: retrievability)
                : fsrs.recallStability(difficulty: card.difficulty, stability: card.stability,
                                       retrievability: retrievability, rating: rating)
        }
        updated.difficulty = fsrs.nextDifficulty(card.difficulty, rating)
        return updated
    }
}
