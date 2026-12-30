import CoreGraphics
import Foundation
import MathDBCore
import SwiftData

/// A set of cards to study, with its own grading and study options.
@Model
final class ProblemSet {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var grading: GradingSettings
    /// Optional only so sets stored before study options existed open: SwiftData can't
    /// fill a new non-optional struct into existing rows. Use `study`.
    private var storedStudy: StudySettings?

    var study: StudySettings {
        get { storedStudy ?? .default }
        set { storedStudy = newValue }
    }

    @Relationship(deleteRule: .cascade, inverse: \Problem.set)
    var problems: [Problem] = []
    /// The folder whose cards come here by default (see `CardDestination`).
    var folder: Folder?

    init(title: String, grading: GradingSettings = .default, study: StudySettings = .default) {
        id = UUID()
        self.title = title
        createdAt = .now
        updatedAt = .now
        self.grading = grading
        storedStudy = study
    }

    /// Cards in the order the user arranged them. (Relationships don't keep order.)
    var orderedProblems: [Problem] {
        problems.sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Today's session: due and new cards within the daily limits.
    func studyQueue(now: Date = .now) -> StudyQueue {
        let today = StudyDay(containing: now)
        var newDone = 0
        var reviewsDone = 0
        for card in problems {
            for log in card.reviews where log.reviewedAt >= today.start {
                switch log.scheduleBefore.phase {
                case .new: newDone += 1
                case .review: reviewsDone += 1
                case .learning, .relearning: break
                }
            }
        }
        let cards = problems.filter { !$0.isSuspended }
            .map { StudyQueue.Card(id: $0.id, order: $0.sortIndex, schedule: $0.schedule) }
        return StudyQueue(cards: cards, settings: study, now: now,
                          newDoneToday: newDone, reviewsDoneToday: reviewsDone)
    }
}

/// A card: a front and a back, each card text (see `CardText`) and optional ink, and
/// the answers that count as correct when an answer is checked.
///
/// The class keeps its first name, `Problem`, so stored sets open without a migration.
@Model
final class Problem {
    @Attribute(.unique) var id: UUID
    var set: ProblemSet?
    var sortIndex: Int
    /// The front, as card text. Stored as `prompt` before cards had backs.
    @Attribute(originalName: "prompt") var front: String
    /// The back, as card text: the answer or explanation shown after revealing.
    var back: String = ""
    /// Handwriting on the front, as `PKDrawing` data.
    @Attribute(.externalStorage) var frontInk: Data? = nil
    @Attribute(.externalStorage) var backInk: Data? = nil
    /// Where in a PDF the card was made from, if it was (see `CardComposer`).
    var pdfSource: PDFSource? = nil
    /// If not empty, a written answer is recognized and checked against these.
    var answers: [AcceptedAnswer]
    /// Optional for the same reason as `ProblemSet.storedStudy`. Use `schedule`.
    private var storedSchedule: CardSchedule?
    /// Left out of study until unsuspended.
    var isSuspended: Bool = false
    /// The note this card was made from, if any.
    var sourceNoteID: UUID? = nil
    /// The `LineKey` values of the note lines the card was made from, so the note can
    /// show which lines are already in a card. Optional so older stores open.
    var sourceLineKeys: [UInt64]? = nil
    /// `0`: `front` is bare LaTeX, from before card text; upgraded at launch (see
    /// `ModelContainer.upgradeCardText`). `1`: card text.
    var textFormat: Int = 0
    var createdAt: Date
    var updatedAt: Date

    @Relationship(deleteRule: .cascade, inverse: \ReviewLog.card)
    var reviews: [ReviewLog] = []

    init(front: String, back: String = "", answers: [AcceptedAnswer] = [], sortIndex: Int) {
        id = UUID()
        self.front = front
        self.back = back
        self.answers = answers
        self.sortIndex = sortIndex
        textFormat = 1
        createdAt = .now
        updatedAt = .now
    }

    var schedule: CardSchedule {
        get { storedSchedule ?? .new }
        set { storedSchedule = newValue }
    }

    var isNew: Bool { schedule.phase == .new }
}

/// One rating of one card: what it was, how long it took, and the card's schedule
/// before, so the rating can be undone.
@Model
final class ReviewLog {
    @Attribute(.unique) var id: UUID
    var card: Problem?
    var reviewedAt: Date
    var ratingRaw: Int
    var scheduleBefore: CardSchedule
    /// Time spent working, not counting idle pauses.
    var activeSeconds: Double
    /// The recognized written answer, if the card checks answers.
    var answerLaTeX: String?
    var wasCorrect: Bool?
    /// The handwriting from the attempt, kept per Settings ▸ Keep Handwriting.
    @Attribute(.externalStorage) var ink: Data?

    init(card: Problem, reviewedAt: Date, rating: Rating, scheduleBefore: CardSchedule,
         activeSeconds: Double, answerLaTeX: String?, wasCorrect: Bool?, ink: Data?) {
        id = UUID()
        self.card = card
        self.reviewedAt = reviewedAt
        ratingRaw = rating.rawValue
        self.scheduleBefore = scheduleBefore
        self.activeSeconds = activeSeconds
        self.answerLaTeX = answerLaTeX
        self.wasCorrect = wasCorrect
        self.ink = ink
    }

    var rating: Rating { Rating(rawValue: ratingRaw) ?? .again }
}

/// One answer that counts as correct, and how to compare against it.
/// A place in a PDF a card came from: the page and the part of it that was circled, in
/// page points from the page's top left.
nonisolated struct PDFSource: Codable, Hashable, Identifiable {
    var pdfID: UUID
    /// Counting from 0.
    var pageIndex: Int
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(pdfID: UUID, pageIndex: Int, rect: CGRect) {
        self.pdfID = pdfID
        self.pageIndex = pageIndex
        x = rect.minX
        y = rect.minY
        width = rect.width
        height = rect.height
    }

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var id: Self { self }
}

nonisolated struct AcceptedAnswer: Codable, Hashable, Identifiable {
    var id = UUID()
    var latex: String
    /// `nil` uses the set's default matching.
    var matching: AnswerMatching?
}
