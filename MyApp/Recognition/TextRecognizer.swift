import CoreGraphics
import Foundation
import Vision

/// Reads handwritten prose with Apple's on-device text recognizer (Vision).
///
/// The math model only knows LaTeX, so text lines go here instead. Nothing leaves the device.
nonisolated enum TextRecognizer {
    /// Recognizes handwriting rendered dark on a white background. Returns the text and
    /// Vision's mean confidence (0–1); empty text if nothing was found.
    ///
    /// - Parameter languageCorrection: Lets Vision favor real words. On for reading prose;
    ///   off when deciding whether ink is a word at all, so math isn't "corrected" into one.
    ///
    /// `@concurrent` so Vision runs off the main actor: with approachable concurrency, a
    /// plain `nonisolated async` function would run on the caller's (main) thread and
    /// stall scrolling and zooming while lines are read.
    @concurrent
    static func recognize(_ image: CGImage, languageCorrection: Bool = true) async throws
        -> (text: String, confidence: Float) {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = languageCorrection
        let observations = try await request.perform(on: image)

        // A line can come back in pieces; read them left to right.
        let candidates = observations
            .sorted { $0.boundingBox.cgRect.minX < $1.boundingBox.cgRect.minX }
            .compactMap { $0.topCandidates(1).first }
        guard !candidates.isEmpty else { return ("", 0) }
        let text = candidates.map(\.string).joined(separator: " ")
        let confidence = candidates.map(\.confidence).reduce(0, +) / Float(candidates.count)
        return (text, confidence)
    }
}
