import Foundation
import MathDBCore
import Observation
import OSLog
import PencilKit
import SwiftData

/// One study session of one set, or of several mixed together: which card is showing, the page written on for it,
/// the timer, checking a written answer, rating, and undo.
///
/// Each card gets a fresh, unsaved note page (`NoteEditorModel` over a `Note` that is
/// never inserted), so studying has the note editor's line boxes and math/text reading.
/// When the card checks answers, the answer is what's circled on the page
/// (`AnswerCircle`), or else the last thing written.
///
/// Scheduling decisions are `MathDBCore`'s (`StudyQueue`, `Scheduler`,
/// `AnswerChecker`); this class applies them to the stored cards and review log.
@MainActor
@Observable
final class StudySession {
    enum Phase: Equatable {
        /// The front is showing; the user works and writes an answer.
        case question
        /// The back is showing; the user rates the card.
        case answer
        /// Only learning cards are left, and the next is due at this time.
        case waiting(until: Date)
        /// Nothing left today.
        case finished
    }

    /// The result of checking a written answer against the card's accepted answers.
    enum Check: Equatable {
        case checking
        case correct(String)
        case incorrect(String)
        case notAnswered
        case failed(String)
    }

    /// The sets studied; their cards are mixed (`StudyQueue.combined`).
    let sets: [ProblemSet]
    /// Shown above the card: the set's title, or "All Sets".
    let title: String
    private(set) var card: Problem?
    private(set) var phase: Phase = .finished
    private(set) var counts = StudyQueue.Counts(new: 0, learning: 0, review: 0)
    private(set) var outcomes: [Rating: Scheduler.Outcome] = [:]
    private(set) var check: Check?
    private(set) var suggestion: Rating?
    private(set) var reviewedCount = 0
    /// Changes for each card, so the canvases start blank (see `CanvasView`).
    private(set) var cardGeneration = 0

    /// The page for the current card: the working, and the answer.
    private(set) var page = StudySession.makePage()

    var canUndo: Bool { !undoStack.isEmpty }

    private let context: ModelContext
    private var queue: StudyQueue
    private var cards: [UUID: Problem]
    private var timer = ActiveTimer(start: .now, idleTimeout: 180)
    private var activeSeconds: TimeInterval = 0
    private var undoStack: [Undo] = []
    private var wakeTask: Task<Void, Never>?
    /// The answer that was checked, and the recognizer that read it, for a handwriting sample.
    private var checkedAnswer: (ink: PKDrawing, readerVersion: String)?

    private struct Undo {
        let card: Problem
        let before: CardSchedule
        let log: ReviewLog
    }

    convenience init(set: ProblemSet, context: ModelContext) {
        self.init(sets: [set], title: set.title, context: context)
    }

    /// Studies several sets at once, mixed; each card keeps its own set's options.
    init(sets: [ProblemSet], title: String, context: ModelContext) {
        self.sets = sets
        self.title = title
        self.context = context
        queue = StudyQueue.combined(sets.map { $0.studyQueue() })
        cards = Dictionary(sets.flatMap(\.problems).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        advance()
        #if DEBUG
        Self.latest = self
        #endif
    }

    #if DEBUG
    /// The session most recently started, for scenarios to watch.
    static weak var latest: StudySession?
    #endif

    /// A card's set's grading and study options (the defaults if it has lost its set).
    private func grading(of card: Problem) -> GradingSettings { card.set?.grading ?? .default }
    private func scheduler(for card: Problem) -> Scheduler { Scheduler(settings: card.set?.study ?? .default) }

    /// Time worked on the current card, not counting idle pauses.
    func activeTime(at date: Date) -> TimeInterval {
        phase == .question ? timer.elapsed(at: date) : activeSeconds
    }

    func isIdle(at date: Date) -> Bool { phase == .question && timer.isIdle(at: date) }

    // MARK: - Intents

    func reveal() {
        guard phase == .question, let card else { return }
        let now = Date.now
        activeSeconds = timer.elapsed(at: now)
        outcomes = scheduler(for: card).outcomes(for: card.schedule, now: now)
        phase = .answer
        guard !card.answers.isEmpty else { return }
        if let answer = answerInk() {
            check = .checking
            Task { await checkAnswer(of: card, ink: answer) }
        } else {
            check = .notAnswered
        }
    }

    func rate(_ rating: Rating) {
        guard phase == .answer, let card, let outcome = outcomes[rating] else { return }
        let before = card.schedule
        card.schedule = outcome.schedule

        let recognized: String? = switch check {
        case .correct(let latex), .incorrect(let latex): latex
        default: nil
        }
        let wasCorrect: Bool? = switch check {
        case .correct: true
        case .incorrect: false
        default: nil
        }
        let log = ReviewLog(card: card, reviewedAt: .now, rating: rating, scheduleBefore: before,
                            activeSeconds: activeSeconds, answerLaTeX: recognized, wasCorrect: wasCorrect,
                            ink: keptInk())
        context.insert(log)
        // A correct answer's reading is confirmed by the card's answer: a handwriting sample.
        if case .correct(let latex) = check, let checkedAnswer {
            HandwritingSamples.record(HandwritingSamples.sample(
                of: checkedAnswer.ink.strokes, label: latex, kind: .math, source: .studyAnswer,
                recognized: latex, recognizerVersion: checkedAnswer.readerVersion))
        }
        if Self.retention == .latestOnly {
            for older in card.reviews where older.id != log.id { older.ink = nil }
        }
        save()

        undoStack.append(Undo(card: card, before: before, log: log))
        queue.answered(card.id, now: outcome.schedule)
        reviewedCount += 1
        advance()
    }

    /// Takes back the last rating and shows that card again.
    func undo() {
        guard let last = undoStack.popLast() else { return }
        last.card.schedule = last.before
        context.delete(last.log)
        save()
        queue.putBack(StudyQueue.Card(id: last.card.id, order: last.card.sortIndex, schedule: last.before))
        reviewedCount -= 1
        advance()
    }

    /// Shows the next learning card now instead of waiting for it.
    func studyAhead() {
        guard let next = queue.nextLearning, let card = cards[next.id] else { return }
        show(card)
    }

    /// Writing counts as activity for the timer.
    func inkDidChange() {
        timer.activity(at: .now)
    }

    /// Whether this card's answer is checked, and so needs an answer written.
    var checksAnswer: Bool { !(card?.answers.isEmpty ?? true) }

    /// The strokes circled as the answer, if a loop has been drawn around some.
    var circledAnswer: AnswerCircle.Found? {
        AnswerCircle.find(in: InkFeatures.strokes(from: page.drawing))
    }

    /// Stops the pages' background reading. Call when studying ends.
    func end() {
        wakeTask?.cancel()
        page.close()
    }

    // MARK: - Private

    private static func makePage() -> NoteEditorModel {
        NoteEditorModel(note: Note())
    }

    /// The answer's ink: what's circled, or else the last line written (or, before the
    /// page has split into lines, all of it).
    private func answerInk() -> PKDrawing? {
        let strokes = page.drawing.strokes
        if let circled = circledAnswer {
            return PKDrawing(strokes: circled.enclosed.map { strokes[$0] })
        }
        if let last = page.lines.last.flatMap({ ink(of: $0) }) { return last }
        return strokes.isEmpty ? nil : page.drawing
    }

    /// One line of the page as its own drawing.
    private func ink(of line: NoteLine) -> PKDrawing? {
        let strokes = page.drawing.strokes
        let picked = line.strokeIndices.filter(strokes.indices.contains).map { strokes[$0] }
        return picked.isEmpty ? nil : PKDrawing(strokes: picked)
    }

    private func advance() {
        wakeTask?.cancel()
        counts = queue.counts
        let now = Date.now
        if let next = queue.next(now: now), let card = cards[next.id] {
            show(card)
        } else if let waiting = queue.nextLearning {
            card = nil
            phase = .waiting(until: waiting.schedule.due)
            wakeTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(waiting.schedule.due.timeIntervalSinceNow, 0) + 0.5))
                guard !Task.isCancelled else { return }
                self?.advance()
            }
        } else {
            card = nil
            phase = .finished
        }
    }

    private func show(_ card: Problem) {
        self.card = card
        phase = .question
        outcomes = [:]
        check = nil
        checkedAnswer = nil
        suggestion = nil
        page.close()
        page = Self.makePage()
        cardGeneration += 1
        timer = ActiveTimer(start: .now, idleTimeout: TimeInterval(grading(of: card).idleTimeoutMinutes * 60))
    }

    private func checkAnswer(of card: Problem, ink: PKDrawing) async {
        let strokes = InkFeatures.strokes(from: ink)
        let result: Check
        var version: String?
        do {
            let recognizer = try await MathRecognizer.shared()
            let latex = try await recognizer.recognize(strokes)
            version = recognizer.version
            let grading = grading(of: card)
            let correct = card.answers.contains { accepted in
                AnswerChecker.matches(latex, accepted.latex, matching: accepted.matching ?? grading.matching,
                                      tolerance: grading.tolerance)
            }
            result = correct ? .correct(latex) : .incorrect(latex)
            DebugTrace.event("study-check", [
                "front": card.front, "read": latex, "accepted": card.answers.map(\.latex),
                "matching": "\(grading.matching)", "correct": correct,
                "normalizedRead": AnswerChecker.normalized(latex),
                "normalizedAccepted": card.answers.map { AnswerChecker.normalized($0.latex) },
            ])
        } catch {
            Log.recognition.error("Couldn't read answer: \(error)")
            result = .failed(error.localizedDescription)
        }
        // The user may have moved on while the answer was read.
        guard self.card?.id == card.id, phase == .answer else { return }
        check = result
        checkedAnswer = version.map { (ink, $0) }
        switch result {
        case .correct: suggestion = grading(of: card).suggestedRating(correct: true, activeTime: activeSeconds)
        case .incorrect: suggestion = .again
        default: suggestion = nil
        }
    }

    /// The attempt's handwriting to keep: the page.
    private func keptInk() -> Data? {
        let work = page.drawing
        guard Self.retention != .none, !work.strokes.isEmpty else { return nil }
        return work.dataRepresentation()
    }

    private static var retention: HandwritingRetention {
        UserDefaults.standard.string(forKey: AppSettings.Key.handwritingRetention)
            .flatMap(HandwritingRetention.init(rawValue:)) ?? AppSettings.Default.handwritingRetention
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.persistence.error("Couldn't save review: \(error)")
        }
    }
}
