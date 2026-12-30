import Foundation

/// LaTeX as plain text that reads like the math: `\frac{d}{dx} x^{2}` is "d/dx x²".
/// For places that can't typeset: list rows, a card's face while it's being typeset,
/// VoiceOver. Unknown commands lose their backslash; nothing is dropped silently.
public enum ReadableMath {
    public static func text(_ latex: String) -> String {
        var parser = Parser(Array(latex))
        let out = parser.parse(until: nil)
        return out.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static let symbols: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ", "sigma": "σ",
        "tau": "τ", "upsilon": "υ", "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π",
        "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "int": "∫", "iint": "∬", "oint": "∮", "sum": "Σ", "prod": "∏", "partial": "∂", "nabla": "∇",
        "infty": "∞", "cdot": "·", "times": "×", "div": "÷", "pm": "±", "mp": "∓",
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "neq": "≠", "ne": "≠", "approx": "≈",
        "equiv": "≡", "sim": "∼", "propto": "∝", "to": "→", "rightarrow": "→", "leftarrow": "←",
        "Rightarrow": "⇒", "implies": "⇒", "Leftrightarrow": "⇔", "iff": "⇔", "mapsto": "↦",
        "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆", "cup": "∪", "cap": "∩",
        "emptyset": "∅", "forall": "∀", "exists": "∃", "neg": "¬", "land": "∧", "lor": "∨",
        "circ": "∘", "degree": "°", "perp": "⊥", "parallel": "∥", "angle": "∠", "ldots": "…",
        "cdots": "⋯", "dots": "…", "prime": "′", "langle": "⟨", "rangle": "⟩", "|": "‖",
        "lbrace": "{", "rbrace": "}", "{": "{", "}": "}", "%": "%", "$": "$", "&": "&", "#": "#",
        "quad": " ", "qquad": " ", ",": " ", ";": " ", ":": " ", "!": "", " ": " ",
    ]
    /// Commands that just style their argument.
    static let styles: Set<String> = [
        "mathbf", "mathrm", "mathit", "mathsf", "mathtt", "mathcal", "mathbb", "boldsymbol",
        "text", "textbf", "textit", "textrm", "mbox", "operatorname", "vec", "bar", "hat",
        "tilde", "overline", "underline", "dot", "ddot", "displaystyle", "textstyle",
    ]
    /// Commands dropped with nothing in their place (sizes, spacing).
    static let ignored: Set<String> = ["left", "right", "big", "Big", "bigg", "Bigg", "limits", "nolimits"]
    static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸",
        "9": "⁹", "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ", "x": "ˣ",
        "T": "ᵀ", "k": "ᵏ", "′": "′",
    ]
    static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈",
        "9": "₉", "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎", "n": "ₙ", "i": "ᵢ", "j": "ⱼ",
        "k": "ₖ", "x": "ₓ", "a": "ₐ", "e": "ₑ", "o": "ₒ", "m": "ₘ", "t": "ₜ",
    ]

    struct Parser {
        let c: [Character]
        var i = 0
        init(_ c: [Character]) { self.c = c }

        mutating func parse(until close: Character?) -> String {
            var out = ""
            while i < c.count {
                let ch = c[i]
                if let close, ch == close { i += 1; return out }
                switch ch {
                case "\\": out += command()
                case "{": i += 1; out += parse(until: "}")
                case "^": i += 1; out += script(ReadableMath.superscripts, marker: "^")
                case "_": i += 1; out += script(ReadableMath.subscripts, marker: "_")
                case "~": i += 1; out += " "
                case "&": i += 1; out += " "
                default: i += 1; out.append(ch)
                }
            }
            return out
        }

        /// One argument: a group, a command, or a character.
        mutating func argument() -> String {
            while i < c.count, c[i] == " " { i += 1 }
            guard i < c.count else { return "" }
            if c[i] == "{" { i += 1; return parse(until: "}") }
            if c[i] == "\\" { return command() }
            defer { i += 1 }
            return String(c[i])
        }

        mutating func script(_ map: [Character: Character], marker: String) -> String {
            let arg = argument()
            let mapped = arg.compactMap { map[$0] }
            if mapped.count == arg.count, !arg.isEmpty { return String(mapped) }
            return arg.count == 1 ? marker + arg : "\(marker)(\(arg))"
        }

        mutating func command() -> String {
            i += 1  // the backslash
            guard i < c.count else { return "" }
            var name = ""
            if c[i].isLetter {
                while i < c.count, c[i].isLetter { name.append(c[i]); i += 1 }
            } else {
                name = String(c[i]); i += 1
            }
            if name == "\\" { return " " }
            if let symbol = ReadableMath.symbols[name] { return symbol }
            if ReadableMath.ignored.contains(name) { return "" }
            if ReadableMath.styles.contains(name) { return argument() }
            switch name {
            case "frac", "dfrac", "tfrac":
                let top = argument(), bottom = argument()
                return "\(group(top))/\(group(bottom))"
            case "sqrt":
                var index = ""
                if i < c.count, c[i] == "[" {
                    i += 1
                    while i < c.count, c[i] != "]" { index.append(c[i]); i += 1 }
                    i += 1
                }
                let radicand = argument()
                let root = index == "3" ? "∛" : index == "4" ? "∜" : index.isEmpty ? "√" : "\(index)√"
                return root + group(radicand)
            case "begin", "end":
                _ = argument()
                return " "
            default:
                return name  // \sin, \lim, \log …
            }
        }

        /// Wraps in parentheses when more than one term.
        func group(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.count <= 1 || t.allSatisfy({ $0.isLetter || $0.isNumber }) ? t : "(\(t))"
        }
    }
}
