import CoreGraphics
@testable import MathDBCore

func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

/// A recognizer that answers from tables, records what it was asked, and can fail or
/// cancel on request.
actor FakeRecognizers: LineRecognizing {
    var math: [[Int]: Candidate] = [:]
    var text: [[Int]: Candidate] = [:]
    var mathError: RecognitionError?
    var textError: RecognitionError?
    var words: Set<String> = []
    private(set) var calls: [String] = []

    init(math: [[Int]: Candidate] = [:], text: [[Int]: Candidate] = [:], words: Set<String> = [],
         mathError: RecognitionError? = nil, textError: RecognitionError? = nil) {
        self.math = math
        self.text = text
        self.words = words
        self.mathError = mathError
        self.textError = textError
    }

    func readMath(_ strokes: [Int]) async throws(RecognitionError) -> Candidate {
        calls.append("math \(strokes)")
        if let mathError { throw mathError }
        guard let candidate = math[strokes] else { throw .nothingRecognized(.math) }
        return candidate
    }

    func readText(_ strokes: [Int], languageCorrection: Bool) async throws(RecognitionError) -> Candidate {
        calls.append("text \(strokes) \(languageCorrection)")
        if let textError { throw textError }
        guard let candidate = text[strokes] else { throw .nothingRecognized(.text) }
        return candidate
    }

    func isWord(_ word: String) async -> Bool {
        words.contains(word.lowercased())
    }
}

func candidate(_ content: String, _ confidence: Float = 0.9) -> Candidate {
    Candidate(content: content, confidence: confidence)
}
