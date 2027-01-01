import Foundation

/// Searching a printed page's text, where a phrase can run over a line break and a word
/// can be hyphenated across one.
public enum BookText {
    public struct Match: Hashable, Sendable {
        /// Where it is in the page's text, in UTF-16 units.
        public let location: Int
        public let length: Int
        /// The words just before and after, lines joined, "…" where they're cut.
        public let before: String
        public let text: String
        public let after: String

        public var range: NSRange { NSRange(location: location, length: length) }
    }

    /// A page's text without the characters only its own fonts can show: math fonts often
    /// use private codes for brackets and roots, which print as empty boxes elsewhere.
    public static func readable(_ text: String) -> String {
        func isUseless(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.properties.generalCategory {
            case .privateUse, .unassigned: true
            case .control: scalar != "\n" && scalar != "\t" && scalar != "\r"
            default: scalar == "\u{FFFD}"
            }
        }
        guard text.unicodeScalars.contains(where: isUseless) else { return text }
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: text.unicodeScalars.filter { !isUseless($0) })
        return String(kept)
    }

    /// A pattern for `query`: case ignored, any space or line break between words,
    /// words hyphenated across lines, curly or straight quotes, and the fi/fl ligatures.
    /// Nil when there's nothing to search for.
    public static func pattern(for query: String) -> NSRegularExpression? {
        let words = query.split(whereSeparator: \.isWhitespace).map { pattern(forWord: String($0)) }
        guard !words.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: words.joined(separator: #"\s+"#), options: .caseInsensitive)
    }

    /// Each place `pattern` matches in a page's text, with `context` characters or so of
    /// the words on both sides.
    public static func matches(of pattern: NSRegularExpression, in page: String, context: Int = 60) -> [Match] {
        let text = page as NSString
        return pattern.matches(in: page, range: NSRange(location: 0, length: text.length)).map { found in
            let range = found.range
            let start = max(range.location - context, 0)
            let end = min(range.upperBound + context, text.length)
            // Whole characters only, so an emoji or accent isn't split.
            let outer = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
            var before = text.substring(with: NSRange(location: outer.location, length: range.location - outer.location))
            var after = text.substring(with: NSRange(location: range.upperBound, length: outer.upperBound - range.upperBound))
            if outer.location > 0 { before = before.firstIndex(where: \.isWhitespace).map { "…" + before[$0...].drop(while: \.isWhitespace) } ?? before }
            if outer.upperBound < text.length { after = after.lastIndex(where: \.isWhitespace).map { after[..<$0] + "…" } ?? after }
            return Match(location: range.location, length: range.length,
                         before: joined(before), text: CardText.joinedLines(text.substring(with: range)), after: joined(after))
        }
    }

    /// Lines joined, keeping whether there was a space at either end.
    private static func joined(_ text: String) -> String {
        let inner = CardText.joinedLines(text)
        guard !inner.isEmpty else { return text.isEmpty ? "" : " " }
        return (text.first?.isWhitespace == true ? " " : "") + inner + (text.last?.isWhitespace == true ? " " : "")
    }

    /// Letters a font may print as one character, longest first, and the ways it can.
    private static let ligatures: [(letters: String, printed: [String])] = [
        ("ffi", ["\u{FB03}", "\u{FB00}i", "f\u{FB01}"]),
        ("ffl", ["\u{FB04}", "\u{FB00}l", "f\u{FB02}"]),
        ("ff", ["\u{FB00}"]), ("fi", ["\u{FB01}"]), ("fl", ["\u{FB02}"]),
    ]

    private static func pattern(forWord word: String) -> String {
        /// A word may break here with a hyphen at the end of the line.
        let lineBreak = #"(?:[-\u00AD]\s*\n\s*)?"#
        let characters = Array(word)
        var result = ""
        var i = 0
        while i < characters.count {
            let c = characters[i]
            let rest = String(characters[i...].prefix(3)).lowercased()
            if let (letters, printed) = ligatures.first(where: { rest.hasPrefix($0.letters) }) {
                let spelled = letters.map(String.init).joined(separator: lineBreak)
                result += "(?:\(([spelled] + printed).joined(separator: "|")))"
                i += letters.count
            } else {
                switch c {
                case "'", "\u{2018}", "\u{2019}": result += "['\u{2018}\u{2019}]"
                case "\"", "\u{201C}", "\u{201D}": result += "[\"\u{201C}\u{201D}]"
                case "-", "\u{2010}", "\u{2011}", "\u{2013}": result += "[-\u{2010}\u{2011}\u{2013}]"
                default: result += NSRegularExpression.escapedPattern(for: String(c))
                }
                i += 1
            }
            if i < characters.count {
                result += "-\u{2010}\u{2011}\u{2013}".contains(c) ? #"\s*"# : lineBreak
            }
        }
        return result
    }
}
