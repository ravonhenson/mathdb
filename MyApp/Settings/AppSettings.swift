import Foundation

/// Keys and defaults for app-wide settings stored in `UserDefaults` (via `@AppStorage`).
/// Grading and study options are per set (see `GradingSettings`, `StudySettings`), not here.
nonisolated enum AppSettings {
    enum Key {
        static let handwritingRetention = "handwritingRetention"
        static let notesShowsDetectedLines = "notes.showsDetectedLines"
        /// The set new cards go to, remembered across notes and PDFs.
        static let cardsLastSetID = "cards.lastSetID"
        /// How circles on a PDF are read: text, math, or auto.
        static let cardsCircleMode = "cards.circleMode"
    }

    enum Default {
        static let handwritingRetention = HandwritingRetention.all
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

