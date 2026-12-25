import Foundation

/// Compares a recognized answer with an accepted one.
public enum AnswerChecker {
    /// Whether `response` matches `accepted` under the given matching.
    ///
    /// As in online math graders (WeBWorK, STACK), what's compared is the *final answer*
    /// of the response, by value unless matching is `.exact`: written work like
    /// `f'(x) = 3x^2` or `2x = 8 \implies x = 4` is graded by its last result (`3x^2`,
    /// `x = 4`, `4`), and that result is checked for equivalence, not for the same text.
    public static func matches(_ response: String, _ accepted: String,
                               matching: AnswerMatching, tolerance: Double = 0.001) -> Bool {
        if matchesWhole(response, accepted, matching: matching, tolerance: tolerance) { return true }
        guard matching != .exact else { return false }
        // An equation answer is compared with the last step only: `x = 3` must not match
        // `y = 3` through the lone side `3`.
        let acceptsEquation = splitTopLevel(normalized(accepted), on: ["="]).count > 1
        return finalAnswers(of: response, includingSide: !acceptsEquation).contains {
            matchesWhole($0, accepted, matching: matching, tolerance: tolerance)
        }
    }

    /// The response's final answer: its last step (after `\implies`, `\therefore`, a
    /// comma, ...), and that step's right-hand side when it's an equation, with
    /// `\boxed{}` unwrapped and `\text{}` words dropped. Empty when that is the whole response.
    public static func finalAnswers(of response: String, includingSide: Bool = true) -> [String] {
        let whole = normalized(response)
        var text = whole
        text = text.replacingOccurrences(of: #"\\boxed\{(.*)\}"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\\(text|mathrm|textbf)\{[^{}]*\}"#, with: ",",
                                         options: .regularExpression)
        let steps = splitTopLevel(text, on: [#"\implies"#, #"\Rightarrow"#, #"\Longrightarrow"#,
                                             #"\iff"#, #"\therefore"#, #"\to"#, #"\rightarrow"#,
                                             ",", ";"])
        guard let last = steps.last else { return [] }
        var result = [last]
        if includingSide, let side = splitTopLevel(last, on: ["="]).dropFirst().last {
            result.append(side)
        }
        result = result.filter { $0 != whole }
        return result
    }

    private static func matchesWhole(_ response: String, _ accepted: String,
                                     matching: AnswerMatching, tolerance: Double) -> Bool {
        let response = normalized(response)
        let accepted = normalized(accepted)
        guard !response.isEmpty, !accepted.isEmpty else { return false }
        if response == accepted { return true }

        switch matching {
        case .exact:
            return false
        case .equivalent:
            return equivalent(response, accepted)
        case .tolerance:
            if let a = constant(response), let b = constant(accepted) {
                return abs(a - b) <= tolerance
            }
            return equivalent(response, accepted)
        }
    }

    /// LaTeX with formatting that doesn't change meaning removed: spaces, `\left`,
    /// `\right`, spacing commands, `\dfrac`/`\tfrac`, braces around one-character
    /// exponents and subscripts, and a trailing period.
    public static func normalized(_ latex: String) -> String {
        var text = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        for (pattern, replacement) in [
            (#"\\(left|right|displaystyle|textstyle)(?![a-zA-Z])"#, ""),
            (#"\\[,;:! ]"#, ""),
            (#"\\(quad|qquad)(?![a-zA-Z])"#, ""),
            (#"\\[dt]frac(?![a-zA-Z])"#, #"\\frac"#),
            (#"([\^_])\{([^{}\\])\}"#, "$1$2"),
            (#"[.,]$"#, ""),
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return removingSpaces(text)
    }

    // MARK: - Private

    /// Splits at separators outside any braces, brackets, or parentheses. A command
    /// separator must not be followed by a letter (`\to` but not `\top`).
    private static func splitTopLevel(_ text: String, on separators: [String]) -> [String] {
        let characters = Array(text)
        var parts: [String] = []
        var current = ""
        var depth = 0
        var i = 0
        outer: while i < characters.count {
            let c = characters[i]
            switch c {
            case "{", "(", "[": depth += 1
            case "}", ")", "]": depth = max(0, depth - 1)
            default: break
            }
            if depth == 0 {
                for separator in separators {
                    let sep = Array(separator)
                    guard i + sep.count <= characters.count, Array(characters[i..<(i + sep.count)]) == sep else { continue }
                    let isCommand = sep.first == "\\"
                    if isCommand, i + sep.count < characters.count, characters[i + sep.count].isLetter { continue }
                    parts.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                    i += sep.count
                    continue outer
                }
            }
            current.append(c)
            i += 1
        }
        parts.append(current.trimmingCharacters(in: .whitespaces))
        return parts.filter { !$0.isEmpty }
    }

    /// Removes whitespace, except one space after a command followed by a letter, so
    /// `\pi r` doesn't become the unknown command `\pir`.
    private static func removingSpaces(_ text: String) -> String {
        var output = ""
        var pendingSpace = false
        var inCommand = false
        for character in text {
            if character.isWhitespace {
                pendingSpace = pendingSpace || inCommand
                inCommand = false
                continue
            }
            if pendingSpace && character.isLetter { output.append(" ") }
            pendingSpace = false
            if character == "\\" {
                inCommand = true
            } else if !character.isLetter {
                inCommand = false
            }
            output.append(character)
        }
        return output
    }

    /// The value of an expression with no variables.
    private static func constant(_ latex: String) -> Double? {
        guard let expression = MathExpression(latex: latex), expression.variables.isEmpty else { return nil }
        let value = expression.evaluate()
        return value.isFinite ? value : nil
    }

    /// Equal as math: an equation matches an equation with equivalent sides, and `x = 3`
    /// matches `3`.
    private static func equivalent(_ response: String, _ accepted: String) -> Bool {
        let responseSides = sides(response)
        let acceptedSides = sides(accepted)
        switch (responseSides.count, acceptedSides.count) {
        case (1, 1):
            return sameValue(responseSides[0], acceptedSides[0])
        case (2, 2):
            return zip(responseSides, acceptedSides).allSatisfy { sameValue($0, $1) }
        case (2, 1) where isSingleName(responseSides[0]):
            return sameValue(responseSides[1], acceptedSides[0])
        case (1, 2) where isSingleName(acceptedSides[0]):
            return sameValue(responseSides[0], acceptedSides[1])
        default:
            return false
        }
    }

    private static func sides(_ latex: String) -> [String] {
        latex.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
    }

    private static func isSingleName(_ latex: String) -> Bool {
        if case .variable? = MathExpression(latex: latex) { true } else { false }
    }

    /// Whether two expressions agree at several sample values of their variables.
    private static func sameValue(_ a: String, _ b: String) -> Bool {
        if normalized(a) == normalized(b) { return true }
        guard let x = MathExpression(latex: a), let y = MathExpression(latex: b) else { return false }
        // Both sides get the same values for every variable either uses, so identities
        // like sin²x + cos²x = 1 hold and x + 1 ≠ y + 1.
        let names = x.variables.union(y.variables).sorted()
        let samples: [Double] = [0.37, 1.13, -0.71, 2.3, -1.9, 0.53, 3.7, -2.6]
        var agreements = 0
        for index in samples.indices {
            var values: [String: Double] = [:]
            for (n, name) in names.enumerated() {
                values[name] = samples[(index + n * 3) % samples.count] + Double(n) * 0.11
            }
            let u = x.evaluate(values)
            let v = y.evaluate(values)
            guard u.isFinite, v.isFinite else { continue }  // outside the domain here
            guard abs(u - v) <= 1e-9 * max(1, abs(u), abs(v)) else { return false }
            agreements += 1
            if names.isEmpty { break }
        }
        return agreements >= (names.isEmpty ? 1 : 3)
    }
}
