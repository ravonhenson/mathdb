import Foundation

/// Keys and defaults for app-wide settings stored in `UserDefaults` (via `@AppStorage`).
/// Grading and study options are per set (see `GradingSettings`, `StudySettings`), not here.
nonisolated enum AppSettings {
    enum Key {
        static let handwritingRetention = "handwritingRetention"
        static let notesShowsDetectedLines = "notes.showsDetectedLines"
        static let answerSource = "study.answerSource"
    }

    enum Default {
        static let handwritingRetention = HandwritingRetention.all
        static let answerSource = AnswerSource.answerBox
    }
}

/// How long the handwriting from graded attempts is kept. Time, grade, and the
/// recognized answer are always kept; this only controls the ink.
nonisolated enum HandwritingRetention: String, CaseIterable, Identifiable {
    case all
    case latestOnly
    case none

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All Attempts"
        case .latestOnly: "Latest Attempt Only"
        case .none: "Don't Keep After Grading"
        }
    }
}

/// Where the answer is written when studying a card that checks answers.
nonisolated enum AnswerSource: String, CaseIterable, Identifiable {
    /// A separate box under the page; everything written there is the answer.
    case answerBox
    /// A line on the page, marked with the Answer tool.
    case selectedLine
    /// The last line written on the page.
    case lastLine

    var id: Self { self }

    var title: String {
        switch self {
        case .answerBox: "Answer Box"
        case .selectedLine: "Selected Line"
        case .lastLine: "Last Line"
        }
    }

    var explanation: String {
        switch self {
        case .answerBox: "Write your answer in a separate box under the page."
        case .selectedLine: "Tap the target button, then tap the line that is your answer."
        case .lastLine: "The last line you write on the page is your answer."
        }
    }

    static var current: AnswerSource {
        UserDefaults.standard.string(forKey: AppSettings.Key.answerSource)
            .flatMap(AnswerSource.init(rawValue:)) ?? AppSettings.Default.answerSource
    }
}
