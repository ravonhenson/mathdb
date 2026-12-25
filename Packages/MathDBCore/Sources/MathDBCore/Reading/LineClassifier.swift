import Foundation

/// Decides whether an Auto line is prose or math, given what both recognizers read.
///
/// A first heuristic, meant to be tuned on real notes; tapping a line's box overrides
/// it. Text wins when Vision read something word-like with reasonable confidence and
/// the math reading doesn't look clearly mathematical.
public enum LineClassifier {
    public static func kind(math: Candidate?, text: Candidate?) -> InkKind {
        guard let text, looksLikeProse(text) else { return .math }
        guard let math, !math.content.isEmpty else { return .text }
        // A confident reading full of math structure stays math, e.g. "x^{2}+y=1".
        if math.confidence >= 0.9 && mathStructure(in: math.content) >= 2 {
            return .math
        }
        return .text
    }

    /// Words of letters, read with some confidence: two or more words of 2+ letters,
    /// or one word of 4+ letters, with letters making up most of the text.
    public static func looksLikeProse(_ reading: Candidate) -> Bool {
        guard reading.confidence >= 0.5 else { return false }
        let characters = reading.content.filter { !$0.isWhitespace }
        guard !characters.isEmpty else { return false }
        let letterRatio = Double(characters.filter(\.isLetter).count) / Double(characters.count)
        guard letterRatio >= 0.6 else { return false }
        let words = reading.content.split(whereSeparator: \.isWhitespace)
            .map { $0.filter(\.isLetter) }
        let wordCount = words.filter { $0.count >= 2 }.count
        return wordCount >= 2 || words.contains { $0.count >= 4 }
    }

    /// Decides whether one word-sized chunk of a prose line is a word or math.
    ///
    /// A chunk is prose if the text reader saw a real word (checked with `isWord`, a
    /// dictionary lookup) or just punctuation. Single letters other than "a" and "I"
    /// are variables, and digits, operators, and function names like "sin" are math.
    public static func chunkKind(_ reading: Candidate?, isWord: (String) async -> Bool) async -> InkKind {
        guard let reading, reading.confidence >= 0.3 else { return .math }
        let text = reading.content.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return .math }
        let core = text.trimmingCharacters(in: .punctuationCharacters)
        if core.isEmpty { return .text }  // punctuation only
        if core.contains(where: { $0.isNumber || "=+<>^_|/\\".contains($0) }) { return .math }
        let words = core.split(whereSeparator: \.isWhitespace).map(String.init)
        for word in words {
            let letters = word.trimmingCharacters(in: .punctuationCharacters)
            if letters.count == 1 {
                guard ["a", "A", "I"].contains(letters) else { return .math }
            } else if mathWords.contains(letters.lowercased()) || !letters.allSatisfy(\.isLetter) {
                return .math
            } else if !(await isWord(letters)) {
                return .math
            }
        }
        return .text
    }

    /// Words that are function or operator names in math, even though they're English.
    private static let mathWords: Set<String> = [
        "sin", "cos", "tan", "sec", "csc", "cot", "log", "ln", "exp", "lim", "max", "min",
        "sup", "inf", "det", "dim", "ker", "deg", "gcd", "mod", "arg",
    ]

    /// How many math-only markers the LaTeX contains: operators, scripts, commands.
    public static func mathStructure(in latex: String) -> Int {
        let markers: [String] = ["=", "+", "^", "_", "\\frac", "\\int", "\\sum", "\\sqrt", "<", ">", "\\le", "\\ge"]
        return markers.reduce(0) { $0 + (latex.contains($1) ? 1 : 0) }
    }
}
