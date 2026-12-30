import Foundation
import Testing
@testable import MathDBCore

/// Fixed calendar and clock, so day boundaries are the same on every machine.
private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// Dec 22 2026, 10:00 UTC.
private let morning = Date(timeIntervalSince1970: 1_797_933_600)

private func minutes(_ outcome: Scheduler.Outcome?) -> Int? {
    if case .minutes(let m)? = outcome?.interval { m } else { nil }
}

private func days(_ outcome: Scheduler.Outcome?) -> Int? {
    if case .days(let d)? = outcome?.interval { d } else { nil }
}

@Suite("Scheduler")
struct SchedulerTests {
    let scheduler = Scheduler(calendar: utc)

    @Test func newCardUsesLearningSteps() {
        let outcomes = scheduler.outcomes(for: .new, now: morning)
        #expect(minutes(outcomes[.again]) == 1)
        #expect(minutes(outcomes[.hard]) == 5)  // halfway between 1m and 10m
        #expect(minutes(outcomes[.good]) == 10)
        // Easy graduates at once; FSRS's initial Easy stability is ~15.7 days.
        #expect(days(outcomes[.easy]) == 16)
        #expect(outcomes[.good]?.schedule.phase == .learning)
        #expect(outcomes[.good]?.schedule.step == 1)
        #expect(outcomes[.easy]?.schedule.phase == .review)
        #expect(outcomes.values.allSatisfy { $0.schedule.reps == 1 && $0.schedule.lastReview == morning })
    }

    @Test func goodThroughTheStepsGraduates() {
        var card = scheduler.next(.new, rating: .good, now: morning).schedule
        let later = morning.addingTimeInterval(600)
        let outcomes = scheduler.outcomes(for: card, now: later)
        #expect(outcomes[.good]?.schedule.phase == .review)
        let goodDays = days(outcomes[.good])!
        #expect(goodDays >= 1)
        #expect(days(outcomes[.easy])! > goodDays)
        #expect(minutes(outcomes[.again]) == 1)
        #expect(minutes(outcomes[.hard]) == 10)  // repeats the current step

        card = outcomes[.good]!.schedule
        // Due at the 4 AM rollover, `goodDays` study days later.
        #expect(card.due == StudyDay(containing: later, calendar: utc).adding(days: goodDays, calendar: utc).start)
        #expect(utc.component(.hour, from: card.due) == 4)
    }

    @Test func reviewIntervalsGrowAndStayOrdered() {
        let card = CardSchedule(phase: .review, stability: 10, difficulty: 5,
                                due: morning, lastReview: morning.addingTimeInterval(-10 * 86_400), reps: 3)
        let outcomes = scheduler.outcomes(for: card, now: morning)
        let hard = days(outcomes[.hard])!, good = days(outcomes[.good])!, easy = days(outcomes[.easy])!
        #expect(hard <= good && good < easy)
        #expect(good > 10)
        #expect(outcomes[.good]!.schedule.stability > 10)
        #expect(outcomes[.good]!.schedule.difficulty < outcomes[.hard]!.schedule.difficulty)

        let again = outcomes[.again]!
        #expect(again.schedule.phase == .relearning)
        #expect(minutes(again) == 10)
        #expect(again.schedule.lapses == 1)
        #expect(again.schedule.stability < 10)
    }

    @Test func relearningReturnsToReview() {
        let lapsed = CardSchedule(phase: .relearning, stability: 2, difficulty: 7, due: morning,
                                  lastReview: morning.addingTimeInterval(-600), reps: 5, lapses: 1)
        let good = scheduler.next(lapsed, rating: .good, now: morning)
        #expect(good.schedule.phase == .review)
        #expect(days(good)! >= 1)
        #expect(good.schedule.lapses == 1)
    }

    @Test func higherRetentionMeansShorterIntervals() {
        let card = CardSchedule(phase: .review, stability: 30, difficulty: 5, due: morning,
                                lastReview: morning.addingTimeInterval(-30 * 86_400), reps: 4)
        var strict = scheduler
        strict.settings.desiredRetention = 0.95
        #expect(days(strict.next(card, rating: .good, now: morning))! < days(scheduler.next(card, rating: .good, now: morning))!)
    }

    @Test func noStepsGraduatesImmediately() {
        var direct = scheduler
        direct.settings.learningSteps = []
        let outcomes = direct.outcomes(for: .new, now: morning)
        #expect(outcomes.values.allSatisfy { $0.schedule.phase == .review })
        #expect(days(outcomes[.again])! >= 1)
    }

    @Test func intervalLabels() {
        #expect(Scheduler.Interval.minutes(1).label == "1m")
        #expect(Scheduler.Interval.minutes(90).label == "1.5h")
        #expect(Scheduler.Interval.days(3).label == "3d")
        #expect(Scheduler.Interval.days(61).label == "2mo")
        #expect(Scheduler.Interval.days(548).label == "1.5y")
    }

    @Test func studyDayRollsOverAtFour() {
        let lateNight = utc.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 1))!
        let day = StudyDay(containing: lateNight, calendar: utc)
        #expect(day.start == utc.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 4)))
        #expect(day.days(until: morning.addingTimeInterval(86_400), calendar: utc) == 1)
    }
}

@Suite("Study queue")
struct StudyQueueTests {
    func card(_ order: Int, _ schedule: CardSchedule) -> StudyQueue.Card {
        StudyQueue.Card(id: UUID(), order: order, schedule: schedule)
    }

    @Test func appliesDailyLimits() {
        let cards = (0..<30).map { card($0, .new) }
            + (30..<40).map { card($0, CardSchedule(phase: .review, due: morning.addingTimeInterval(-3600))) }
        var settings = StudySettings()
        settings.newCardsPerDay = 5
        settings.reviewsPerDay = 8
        let queue = StudyQueue(cards: cards, settings: settings, now: morning,
                               newDoneToday: 2, reviewsDoneToday: 1, calendar: utc)
        #expect(queue.counts == .init(new: 3, learning: 0, review: 7))
    }

    @Test func combinedSetsAreInterleaved() {
        var settings = StudySettings()
        settings.newCardsPerDay = 2
        let a = (0..<3).map { card($0, .new) }
        let b = (0..<3).map { card($0, .new) }
        let reviewA = card(5, CardSchedule(phase: .review, due: morning))
        let reviewB = card(5, CardSchedule(phase: .review, due: morning))
        let queueA = StudyQueue(cards: a + [reviewA], settings: settings, now: morning, calendar: utc)
        let queueB = StudyQueue(cards: b + [reviewB], settings: settings, now: morning, calendar: utc)
        var queue = StudyQueue.combined([queueA, queueB])
        #expect(queue.counts == StudyQueue.Counts(new: 4, learning: 0, review: 2), "each set keeps its own limit")
        var shown: [UUID] = []
        while let next = queue.next(now: morning) {
            shown.append(next.id)
            queue.answered(next.id, now: CardSchedule(phase: .review, due: morning.addingTimeInterval(86_400 * 3)))
        }
        let newShown = shown.filter { id in (a + b).contains { $0.id == id } }
        #expect(newShown == [a[0].id, b[0].id, a[1].id, b[1].id], "new cards take turns between the sets")
        #expect(shown.count == 6)
    }

    @Test func learningComesFirstWhenDueAndAheadWhenNothingElse() {
        let review = card(0, CardSchedule(phase: .review, due: morning))
        let learning = card(1, CardSchedule(phase: .learning, due: morning.addingTimeInterval(300)))
        var queue = StudyQueue(cards: [review, learning], settings: .default, now: morning, calendar: utc)
        #expect(queue.next(now: morning)?.id == review.id)
        #expect(queue.next(now: morning.addingTimeInterval(400))?.id == learning.id)

        queue.answered(review.id, now: CardSchedule(phase: .review, due: morning.addingTimeInterval(86_400 * 3)))
        // Only a learning card due in 5 minutes is left: shown early (within 20 minutes).
        #expect(queue.next(now: morning)?.id == learning.id)
        #expect(queue.counts == .init(new: 0, learning: 1, review: 0))
    }

    @Test func againKeepsCardInSessionAndUndoPutsItFirst() {
        let new = card(0, .new)
        let other = card(1, .new)
        var queue = StudyQueue(cards: [new, other], settings: .default, now: morning, calendar: utc)
        #expect(queue.next(now: morning)?.id == new.id)
        queue.answered(new.id, now: CardSchedule(phase: .learning, due: morning.addingTimeInterval(60)))
        #expect(queue.counts == .init(new: 1, learning: 1, review: 0))
        #expect(queue.next(now: morning)?.id == other.id)
        #expect(queue.next(now: morning.addingTimeInterval(61))?.id == new.id)

        queue.putBack(new)
        #expect(queue.next(now: morning)?.id == new.id)
        #expect(queue.counts == .init(new: 2, learning: 0, review: 0))
    }

    @Test func spreadsNewCardsThroughReviews() {
        let reviews = (0..<6).map { card($0, CardSchedule(phase: .review, due: morning)) }
        let news = (6..<8).map { card($0, .new) }
        var queue = StudyQueue(cards: reviews + news, settings: .default, now: morning, calendar: utc)
        var phases: [CardSchedule.Phase] = []
        while let next = queue.next(now: morning) {
            phases.append(next.schedule.phase)
            queue.answered(next.id, now: CardSchedule(phase: .review, due: morning.addingTimeInterval(86_400 * 5)))
        }
        #expect(phases.count == 8)
        #expect(phases.first == .review)
        #expect(phases.last == .review)
    }
}

@Suite("Grading")
struct GradingTests {
    @Test func suggestsByCorrectnessAndTime() {
        let grading = GradingSettings.default
        #expect(grading.suggestedRating(correct: nil, activeTime: 10) == nil)
        #expect(grading.suggestedRating(correct: false, activeTime: 10) == .again)
        #expect(grading.suggestedRating(correct: true, activeTime: 60) == .easy)
        #expect(grading.suggestedRating(correct: true, activeTime: 200) == .good)
        #expect(grading.suggestedRating(correct: true, activeTime: 400) == .hard)
    }

    @Test func timerPausesWhenIdle() {
        var timer = ActiveTimer(start: morning, idleTimeout: 180)
        timer.activity(at: morning.addingTimeInterval(60))
        // Ten minutes away from the page count as only the three-minute timeout.
        timer.activity(at: morning.addingTimeInterval(660))
        #expect(timer.elapsed(at: morning.addingTimeInterval(690)) == 60 + 180 + 30)
        #expect(timer.isIdle(at: morning.addingTimeInterval(1000)))
    }
}
