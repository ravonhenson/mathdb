import Foundation

/// One recognizer's reading of some ink: LaTeX or plain text, with its confidence (0–1).
public struct Candidate: Equatable, Sendable {
    public var content: String
    public var confidence: Float

    public init(content: String, confidence: Float) {
        self.content = content
        self.confidence = confidence
    }
}

/// Why ink couldn't be read.
public enum RecognitionError: Error, Equatable, Codable, Sendable, LocalizedError {
    /// The read was stopped because the ink changed. Never cached or shown.
    case cancelled
    /// The recognizer ran but found nothing.
    case nothingRecognized(InkKind)
    /// Too much ink for the math model in one line.
    case tooLong(points: Int, limit: Int)
    /// The recognizer couldn't run at all (e.g. the model failed to load).
    case unavailable(String)
    /// Anything else, with the underlying error's description.
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled: "Reading was stopped."
        case .nothingRecognized(.math): "Couldn't read this as math."
        case .nothingRecognized(.text): "No text found."
        case .tooLong(let points, let limit):
            "This line has \(points) points; the math reader handles at most \(limit). Try splitting it."
        case .unavailable(let reason): "The recognizer isn't available: \(reason)"
        case .failed(let reason): reason
        }
    }

    public var message: String { errorDescription ?? "Couldn't read this line." }
}

/// The recognizers, bound to one line's strokes. Stroke indices are relative to the line.
///
/// The app implements this with Core ML (math), Vision (text), and the system spell
/// checker; tests use fakes.
public protocol LineRecognizing: Sendable {
    func readMath(_ strokes: [Int]) async throws(RecognitionError) -> Candidate
    func readText(_ strokes: [Int], languageCorrection: Bool) async throws(RecognitionError) -> Candidate
    /// Whether `word` is a word in the user's language.
    func isWord(_ word: String) async -> Bool
}

/// A line's reading, independent of where the line sits on the page. Saved with the
/// note, keyed by `LineKey`.
public enum LineReading: Equatable, Codable, Sendable {
    /// Left to right. A single math run is a display equation; otherwise the line is
    /// prose, with any math runs inline.
    case runs([RunReading])
    case failed(RecognitionError)

    /// A whole line read as one kind.
    init(_ result: Result<Candidate, RecognitionError>, kind: InkKind, strokes: [Int]) {
        switch result {
        case .success(let candidate): self = .runs([RunReading(kind: kind, content: candidate.content, strokes: strokes)])
        case .failure(let error): self = .failed(error)
        }
    }
}

/// A stretch of a line read as one kind.
public struct RunReading: Equatable, Codable, Sendable {
    public var kind: InkKind
    public var content: String
    /// Indices into the line's strokes.
    public var strokes: [Int]

    public init(kind: InkKind, content: String, strokes: [Int]) {
        self.kind = kind
        self.content = content
        self.strokes = strokes
    }
}
