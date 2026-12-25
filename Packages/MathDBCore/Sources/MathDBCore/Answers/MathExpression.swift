import Foundation

/// A parsed arithmetic expression, from the LaTeX a student writes as an answer:
/// numbers, variables (`x`, `x_1`, `\theta`), `+ - \cdot \times \div /`, implicit
/// multiplication (`2x`, `(x+1)(x-1)`), powers, `\frac`, `\sqrt`, and the common
/// functions. Anything else fails to parse, and the answer is compared as text instead.
public indirect enum MathExpression: Hashable, Sendable {
    case number(Double)
    case variable(String)
    case negate(MathExpression)
    case add(MathExpression, MathExpression)
    case subtract(MathExpression, MathExpression)
    case multiply(MathExpression, MathExpression)
    case divide(MathExpression, MathExpression)
    case power(MathExpression, MathExpression)
    case function(String, MathExpression)

    public init?(latex: String) {
        var parser = Parser(tokens: Tokenizer.tokens(latex))
        guard let expression = parser.parseExpression(), parser.isAtEnd else { return nil }
        self = expression
    }

    public var variables: Set<String> {
        switch self {
        case .number: []
        case .variable(let name): [name]
        case .negate(let a), .function(_, let a): a.variables
        case .add(let a, let b), .subtract(let a, let b), .multiply(let a, let b),
             .divide(let a, let b), .power(let a, let b):
            a.variables.union(b.variables)
        }
    }

    /// The value with the given variable values; non-finite results (division by zero,
    /// a root of a negative) come back as NaN or infinity.
    public func evaluate(_ values: [String: Double] = [:]) -> Double {
        switch self {
        case .number(let value): value
        case .variable(let name): values[name] ?? .nan
        case .negate(let a): -a.evaluate(values)
        case .add(let a, let b): a.evaluate(values) + b.evaluate(values)
        case .subtract(let a, let b): a.evaluate(values) - b.evaluate(values)
        case .multiply(let a, let b): a.evaluate(values) * b.evaluate(values)
        case .divide(let a, let b): a.evaluate(values) / b.evaluate(values)
        case .power(let a, let b): pow(a.evaluate(values), b.evaluate(values))
        case .function(let name, let a): Self.apply(name, a.evaluate(values))
        }
    }

    static let functions: Set<String> = ["sin", "cos", "tan", "sec", "csc", "cot", "arcsin", "arccos",
                                         "arctan", "sinh", "cosh", "tanh", "ln", "log", "exp", "sqrt", "abs"]

    private static func apply(_ name: String, _ x: Double) -> Double {
        switch name {
        case "sin": sin(x)
        case "cos": cos(x)
        case "tan": tan(x)
        case "sec": 1 / cos(x)
        case "csc": 1 / sin(x)
        case "cot": 1 / tan(x)
        case "arcsin": asin(x)
        case "arccos": acos(x)
        case "arctan": atan(x)
        case "sinh": sinh(x)
        case "cosh": cosh(x)
        case "tanh": tanh(x)
        case "ln": log(x)
        case "log": log10(x)
        case "exp": exp(x)
        case "sqrt": x.squareRoot()
        case "abs": abs(x)
        default: .nan
        }
    }
}

// MARK: - Tokens

enum Token: Hashable {
    case number(Double)
    /// A variable name: a letter, or a Greek letter command without its backslash.
    case name(String)
    case command(String)
    case symbol(Character)
}

enum Tokenizer {
    /// Commands that only affect spacing or sizing, and are dropped.
    static let ignored: Set<String> = ["left", "right", "displaystyle", "textstyle", "quad", "qquad",
                                       ",", ";", ":", "!", " ", "big", "Big", "bigg", "Bigg", "mathrm"]

    static let greek: Set<String> = ["alpha", "beta", "gamma", "delta", "epsilon", "varepsilon", "zeta", "eta",
                                     "theta", "vartheta", "iota", "kappa", "lambda", "mu", "nu", "xi", "rho",
                                     "sigma", "tau", "upsilon", "phi", "varphi", "chi", "psi", "omega",
                                     "Gamma", "Delta", "Theta", "Lambda", "Xi", "Sigma", "Phi", "Psi", "Omega"]

    static func tokens(_ latex: String) -> [Token] {
        var tokens: [Token] = []
        let characters = Array(latex)
        var i = 0
        while i < characters.count {
            let c = characters[i]
            if c.isWhitespace {
                i += 1
            } else if c.isNumber || (c == "." && i + 1 < characters.count && characters[i + 1].isNumber) {
                var j = i
                while j < characters.count, characters[j].isNumber || characters[j] == "." { j += 1 }
                tokens.append(.number(Double(String(characters[i..<j])) ?? .nan))
                i = j
            } else if c.isLetter {
                tokens.append(.name(String(c)))
                i += 1
            } else if c == "\\" {
                var j = i + 1
                if j < characters.count, !characters[j].isLetter {
                    // A one-character command: \{ \} \, \; \! and so on.
                    let symbol = characters[j]
                    switch symbol {
                    case "{": tokens.append(.symbol("("))
                    case "}": tokens.append(.symbol(")"))
                    default: break  // spacing
                    }
                    i = j + 1
                    continue
                }
                while j < characters.count, characters[j].isLetter { j += 1 }
                let name = String(characters[(i + 1)..<j])
                i = j
                if ignored.contains(name) { continue }
                if greek.contains(name) {
                    tokens.append(.name(name))
                } else {
                    switch name {
                    case "cdot", "times": tokens.append(.symbol("*"))
                    case "div": tokens.append(.symbol("/"))
                    case "dfrac", "tfrac": tokens.append(.command("frac"))
                    case "lbrace": tokens.append(.symbol("("))
                    case "rbrace": tokens.append(.symbol(")"))
                    default: tokens.append(.command(name))
                    }
                }
            } else {
                switch c {
                case "−", "–": tokens.append(.symbol("-"))
                case "×", "·", "⋅": tokens.append(.symbol("*"))
                case "÷": tokens.append(.symbol("/"))
                case "[": tokens.append(.symbol("("))
                case "]": tokens.append(.symbol(")"))
                default: tokens.append(.symbol(c))
                }
                i += 1
            }
        }
        return tokens
    }
}

// MARK: - Parser

struct Parser {
    let tokens: [Token]
    var position = 0
    /// How many `|…|` groups are open: inside one, `|` closes it rather than starting
    /// an implicit product.
    private var openBars = 0

    init(tokens: [Token]) { self.tokens = tokens }

    var isAtEnd: Bool { position >= tokens.count }
    private var current: Token? { isAtEnd ? nil : tokens[position] }

    private mutating func take(_ symbol: Character) -> Bool {
        guard current == .symbol(symbol) else { return false }
        position += 1
        return true
    }

    /// expression := term (('+' | '-') term)*
    mutating func parseExpression() -> MathExpression? {
        guard var result = parseTerm() else { return nil }
        while true {
            if take("+") {
                guard let rhs = parseTerm() else { return nil }
                result = .add(result, rhs)
            } else if take("-") {
                guard let rhs = parseTerm() else { return nil }
                result = .subtract(result, rhs)
            } else {
                return result
            }
        }
    }

    /// term := unary (('*' | '/' | implicit) unary)*
    private mutating func parseTerm() -> MathExpression? {
        guard var result = parseUnary() else { return nil }
        while true {
            if take("*") {
                guard let rhs = parseUnary() else { return nil }
                result = .multiply(result, rhs)
            } else if take("/") {
                guard let rhs = parseUnary() else { return nil }
                result = .divide(result, rhs)
            } else if startsPrimary {
                guard let rhs = parsePower() else { return nil }
                result = .multiply(result, rhs)
            } else {
                return result
            }
        }
    }

    /// unary := ('-' | '+') unary | power
    private mutating func parseUnary() -> MathExpression? {
        if take("-") { return parseUnary().map { .negate($0) } }
        if take("+") { return parseUnary() }
        return parsePower()
    }

    /// power := primary ('^' argument)?
    private mutating func parsePower() -> MathExpression? {
        guard let base = parsePrimary() else { return nil }
        if take("^") {
            guard let exponent = parseArgument(allowingUnary: true) else { return nil }
            return .power(base, exponent)
        }
        return base
    }

    private var startsPrimary: Bool {
        switch current {
        case .number, .name: true
        case .command(let name): name == "frac" || name == "sqrt" || name == "pi" || name == "infty"
            || MathExpression.functions.contains(name)
        case .symbol(let c): c == "(" || c == "{" || (c == "|" && openBars == 0)
        case nil: false
        }
    }

    /// A braced group, or a single token, as after `^`, `\frac`, or `\sqrt`.
    private mutating func parseArgument(allowingUnary: Bool = false) -> MathExpression? {
        if take("{") {
            guard let inner = parseExpression(), take("}") else { return nil }
            return inner
        }
        if allowingUnary, take("-") { return parseArgument().map { .negate($0) } }
        switch current {
        case .number(let value):
            // `x^23` means x^2·3 in LaTeX; only the first digit is the exponent.
            position += 1
            return .number(value)
        case .name(let name):
            position += 1
            return .variable(name)
        default:
            return parsePrimary()
        }
    }

    private mutating func parsePrimary() -> MathExpression? {
        guard let token = current else { return nil }
        switch token {
        case .number(let value):
            position += 1
            return .number(value)

        case .name(let name):
            position += 1
            // A subscript is part of the name: x_1, a_{n}.
            if take("_") {
                guard let subscriptName = subscriptText() else { return nil }
                return .variable("\(name)_\(subscriptName)")
            }
            if name == "e" { return .number(M_E) }
            return .variable(name)

        case .command(let name):
            position += 1
            switch name {
            case "pi": return .number(.pi)
            case "infty": return .number(.infinity)
            case "frac":
                guard let numerator = parseArgument(), let denominator = parseArgument() else { return nil }
                return .divide(numerator, denominator)
            case "sqrt":
                var index: MathExpression?
                if take("(") {  // \sqrt[n]{x}: the tokenizer turns [ ] into ( )
                    guard let n = parseExpression(), take(")") else { return nil }
                    index = n
                }
                guard let radicand = parseArgument() else { return nil }
                if let index { return .power(radicand, .divide(.number(1), index)) }
                return .function("sqrt", radicand)
            case _ where MathExpression.functions.contains(name):
                // \sin^2 x means (\sin x)^2.
                var exponent: MathExpression?
                if take("^") {
                    guard let e = parseArgument(allowingUnary: true) else { return nil }
                    exponent = e
                }
                guard let argument = parsePower() else { return nil }
                let applied = MathExpression.function(name, argument)
                return exponent.map { .power(applied, $0) } ?? applied
            default:
                return nil
            }

        case .symbol(let c):
            switch c {
            case "(", "{":
                position += 1
                guard let inner = parseExpression(), take(c == "(" ? ")" : "}") else { return nil }
                return inner
            case "|":
                position += 1
                openBars += 1
                let inner = parseExpression()
                openBars -= 1
                guard let inner, take("|") else { return nil }
                return .function("abs", inner)
            default:
                return nil
            }
        }
    }

    private mutating func subscriptText() -> String? {
        if take("{") {
            var text = ""
            while let token = current, token != .symbol("}") {
                switch token {
                case .number(let value): text += value == value.rounded() ? String(Int(value)) : String(value)
                case .name(let name): text += name
                default: return nil
                }
                position += 1
            }
            return take("}") ? text : nil
        }
        switch current {
        case .number(let value):
            position += 1
            return String(Int(value))
        case .name(let name):
            position += 1
            return name
        default:
            return nil
        }
    }
}
