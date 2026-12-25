import Foundation
import MathDBCore
import PencilKit
import UIKit

/// The production recognizers for one line: the Core ML math model, Vision for text,
/// and the system spell checker. Stroke indices are relative to the line.
nonisolated struct InkLineRecognizers: LineRecognizing {
    let math: MathRecognizer
    let strokes: [PKStroke]
    /// Each stroke's points, parallel to `strokes`.
    let points: [[SIMD2<Float>]]

    func readMath(_ indices: [Int]) async throws(RecognitionError) -> Candidate {
        do {
            let result = try await math.recognizeWithConfidence(indices.map { points[$0] })
            guard !result.latex.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw RecognitionError.nothingRecognized(.math)
            }
            return Candidate(content: result.latex, confidence: result.confidence)
        } catch {
            throw Self.recognitionError(error)
        }
    }

    func readText(_ indices: [Int], languageCorrection: Bool) async throws(RecognitionError) -> Candidate {
        guard let image = await InkRasterizer.image(of: indices.map { strokes[$0] }) else {
            throw .nothingRecognized(.text)
        }
        do {
            let result = try await TextRecognizer.recognize(image, languageCorrection: languageCorrection)
            guard !result.text.isEmpty else { throw RecognitionError.nothingRecognized(.text) }
            return Candidate(content: result.text, confidence: result.confidence)
        } catch {
            throw Self.recognitionError(error)
        }
    }

    func isWord(_ word: String) async -> Bool {
        await SpellChecker.isWord(word)
    }

    /// Maps any error to a `RecognitionError`. Vision reports a cancelled request as an
    /// ordinary error, so the task's cancellation is checked too.
    private static func recognitionError(_ error: any Error) -> RecognitionError {
        if Task.isCancelled || error is CancellationError { return .cancelled }
        if let error = error as? RecognitionError { return error }
        if case MathRecognizer.RecognizerError.tooManyPoints(let count) = error {
            return .tooLong(points: count, limit: MathRecognizer.maxPoints)
        }
        return .failed(error.localizedDescription)
    }
}

/// Checks words against the system dictionary in the user's language.
enum SpellChecker {
    private static let checker = UITextChecker()

    /// The first of the user's preferred languages the checker supports, else English.
    private static let language: String = {
        let available = Set(UITextChecker.availableLanguages)
        for preferred in Locale.preferredLanguages {
            let underscored = preferred.replacingOccurrences(of: "-", with: "_")
            if available.contains(underscored) { return underscored }
            let base = String(preferred.prefix { $0 != "-" })
            if let match = available.first(where: { $0 == base || $0.hasPrefix(base + "_") }) { return match }
        }
        return "en_US"
    }()

    static func isWord(_ word: String) -> Bool {
        let range = NSRange(location: 0, length: (word as NSString).length)
        return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false,
                                             language: language).location == NSNotFound
    }
}
