import CoreML
import CryptoKit
import Foundation

/// Runs the bundled Core ML model (exported by `ml/export_coreml.py`) off the main actor.
actor MathRecognizer {
    enum RecognizerError: LocalizedError {
        case missingResource(String)
        case tooManyPoints(Int)
        case unexpectedOutput

        var errorDescription: String? {
            switch self {
            case .missingResource(let name):
                "\(name) is missing from the app bundle. Run ml/export_coreml.py."
            case .tooManyPoints(let count):
                "This ink has \(count) points; the model handles at most \(MathRecognizer.maxPoints). Try a shorter expression."
            case .unexpectedOutput:
                "The model returned output in an unexpected format."
            }
        }
    }

    /// The longest ink the model saw in training (`train --max-points`).
    static let maxPoints = 2048

    private let model: MLModel
    private let decoder: CTCDecoder
    /// Identifies this exact model and vocabulary: a hash of their bytes. Part of every
    /// cached reading's key, so retraining re-reads old lines while ordinary rebuilds
    /// (which don't change the model) keep them.
    nonisolated let version: String

    init() async throws {
        guard let modelURL = Bundle.main.url(forResource: "MathCTC", withExtension: "mlmodelc") else {
            throw RecognizerError.missingResource("MathCTC.mlpackage")
        }
        guard let vocabularyURL = Bundle.main.url(forResource: "vocab", withExtension: "json") else {
            throw RecognizerError.missingResource("vocab.json")
        }
        model = try await MLModel.load(contentsOf: modelURL, configuration: MLModelConfiguration())
        decoder = try CTCDecoder(contentsOf: vocabularyURL)
        version = Self.fingerprint(of: [modelURL.appending(path: "model.mil"),
                                        modelURL.appending(path: "weights/weight.bin"),
                                        vocabularyURL])
    }

    /// A short SHA-256 of the files' contents; files that can't be read are skipped.
    private static func fingerprint(of files: [URL]) -> String {
        var hash = SHA256()
        for file in files {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            hash.update(data: data)
        }
        return "mathctc-" + hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    @MainActor private static var sharedLoad: Task<MathRecognizer, any Error>?

    /// The app-wide recognizer. The model loads on first use and is shared after that.
    @MainActor static func shared() async throws -> MathRecognizer {
        if let sharedLoad {
            return try await sharedLoad.value
        }
        let load = Task { try await MathRecognizer() }
        sharedLoad = load
        do {
            return try await load.value
        } catch {
            sharedLoad = nil  // allow a retry next time
            throw error
        }
    }

    /// Recognizes strokes (from `InkFeatures.strokes(from:)`) and returns LaTeX.
    func recognize(_ strokes: [[SIMD2<Float>]]) async throws -> String {
        try await recognizeWithConfidence(strokes).latex
    }

    /// Recognizes strokes and returns LaTeX with the model's confidence (0–1).
    func recognizeWithConfidence(_ strokes: [[SIMD2<Float>]]) async throws -> (latex: String, confidence: Float) {
        let features = InkFeatures.features(from: strokes)
        guard !features.isEmpty else { return ("", 0) }
        guard features.count <= Self.maxPoints else {
            throw RecognizerError.tooManyPoints(features.count)
        }

        let scalars = features.flatMap { [$0.x, $0.y, $0.z, $0.w] }
        let ink = MLShapedArray<Float>(scalars: scalars, shape: [1, features.count, InkFeatures.featureCount])
        let input = try MLDictionaryFeatureProvider(dictionary: ["ink": MLMultiArray(ink)])

        let output = try await model.prediction(from: input)
        guard let logProbs = output.featureValue(for: "log_probs")?.multiArrayValue else {
            throw RecognizerError.unexpectedOutput
        }
        return decoder.decodeWithConfidence(MLShapedArray<Float>(converting: logProbs))
    }
}
