import Foundation

/// The text of a card's face: prose with `$inline math$` and `$$display math$$`, one
/// paragraph per line; `\$` is a literal dollar sign. The same shape as a note's
/// document, so a face renders with the notes renderer and lines from a note become a
/// card without loss.
public enum CardText {
    /// The face as document parts, for rendering.
    public static func parts(_ text: String) -> [NoteDocument.Part] {
        var builder = Builder()
        let characters = Array(text)
        var i = 0
        while i < characters.count {
            let c = characters[i]
            if c == "\\", i + 1 < characters.count, characters[i + 1] == "$" {
                builder.text.append("$")
                i += 2
            } else if c == "$", i + 1 < characters.count, characters[i + 1] == "$",
                      let close = find("$$", in: characters, from: i + 2) {
                builder.equation(String(characters[(i + 2)..<close]))
                i = close + 2
            } else if c == "$", let close = find("$", in: characters, from: i + 1), close > i + 1 {
                builder.inlineMath(String(characters[(i + 1)..<close]))
                i = close + 1
            } else if c == "\n" {
                builder.endParagraph()
                i += 1
            } else {
                builder.text.append(c)
                i += 1
            }
        }
        builder.endParagraph()
        return builder.parts
    }

    /// The face as a document, for rendering with `renderJSON`.
    public static func document(_ text: String) -> NoteDocument {
        NoteDocument(parts: parts(text))
    }

    /// Card text for document parts: a note's lines become a card face. Columns are read
    /// left to right; placeholders for unread lines are left out.
    public static func text(from parts: [NoteDocument.Part]) -> String {
        var lines: [String] = []
        for part in parts {
            switch part {
            case .paragraph(let inlines):
                lines.append(NoteDocument.joinInlines(inlines.map { inline in
                    switch inline {
                    case .text(let text): text.replacingOccurrences(of: "$", with: "\\$")
                    case .math(let latex): "$\(latex)$"
                    }
                }))
            case .equations(let rows):
                lines += rows.map { "$$\($0)$$" }
            case .columns(let columns):
                lines += columns.map { text(from: $0.parts) }.filter { !$0.isEmpty }
            case .gap, .pending, .unreadable:
                continue
            }
        }
        return lines.joined(separator: "\n")
    }

    /// A one-line summary for lists: math kept as LaTeX source, without dollar signs.
    public static func summary(_ text: String) -> String {
        parts(text).compactMap { part -> String? in
            switch part {
            case .paragraph(let inlines):
                NoteDocument.joinInlines(inlines.map { inline in
                    switch inline {
                    case .text(let text): text
                    case .math(let latex): ReadableMath.text(latex)
                    }
                })
            case .equations(let rows): rows.map(ReadableMath.text).joined(separator: "  ")
            default: nil
            }
        }.joined(separator: "  ")
    }

    // MARK: - Private

    private static func find(_ delimiter: String, in characters: [Character], from start: Int) -> Int? {
        let pattern = Array(delimiter)
        var i = start
        while i + pattern.count <= characters.count {
            if characters[i] == "\\" { i += 2; continue }  // skip escapes like \$
            if Array(characters[i..<(i + pattern.count)]) == pattern { return i }
            i += 1
        }
        return nil
    }

    private struct Builder {
        var parts: [NoteDocument.Part] = []
        var inlines: [NoteDocument.Inline] = []
        var text = ""

        mutating func endText() {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { inlines.append(.text(trimmed)) }
            text = ""
        }

        mutating func endParagraph() {
            endText()
            if !inlines.isEmpty { parts.append(.paragraph(inlines)) }
            inlines = []
        }

        mutating func inlineMath(_ latex: String) {
            endText()
            inlines.append(.math(latex.trimmingCharacters(in: .whitespaces)))
        }

        mutating func equation(_ latex: String) {
            endParagraph()
            let row = latex.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !row.isEmpty else { return }
            if case .equations(let rows)? = parts.last {
                parts[parts.count - 1] = .equations(rows + [row])
            } else {
                parts.append(.equations([row]))
            }
        }
    }

    // MARK: Building cards

    /// The LaTeX of a face that is just one piece of math (`$$…$$` or `$…$`, as Write
    /// Math enters it), to check written answers against. Nil for prose, mixed text, or
    /// several pieces of math.
    public static func answer(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for fence in ["$$", "$"] where trimmed.hasPrefix(fence) && trimmed.hasSuffix(fence)
            && trimmed.count > 2 * fence.count {
            let inner = trimmed.dropFirst(fence.count).dropLast(fence.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty || inner.contains("$") ? nil : inner
        }
        return nil
    }

    /// Text taken from a printed page, as face text: lines joined into one paragraph
    /// (words hyphenated across a line break rejoined), spaces collapsed, and `$`
    /// escaped so it can't start math.
    public static func printed(_ text: String) -> String {
        joinedLines(text).replacingOccurrences(of: "$", with: "\\$")
    }

    /// The same as plain text: nothing is escaped.
    public static func joinedLines(_ text: String) -> String {
        var joined = ""
        for line in BookText.readable(text).split(whereSeparator: \.isNewline) {
            let piece = line.trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty else { continue }
            if joined.last == "-", let first = piece.first, first.isLowercase,
               joined.dropLast().last?.isLetter == true {
                joined.removeLast()
            } else if !joined.isEmpty {
                joined.append(" ")
            }
            joined.append(piece)
        }
        return joined.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }

    /// Whether text taken from a printed page is (mostly) math, so its picture should be
    /// read as LaTeX: there's no text at all (math drawn as shapes, or a scan), or it has
    /// math symbols and fewer than three words. Prose that mentions math stays text.
    public static func looksLikeMath(_ printed: String) -> Bool {
        let text = printed.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return true }
        let functions: Set<String> = ["sin", "cos", "tan", "cot", "sec", "csc", "log", "exp",
                                      "lim", "max", "min", "det", "arg", "sup", "inf", "mod"]
        let words = text.split(whereSeparator: { !$0.isLetter })
            .filter { $0.count >= 3 && !functions.contains($0.lowercased()) && $0.allSatisfy(\.isASCII) }
        if words.count >= 3 { return false }
        let symbols = Set("=+−-^×÷·√∫∑∏≤≥≠≈∞±∂∇→′/<>|")
        if text.contains(where: { symbols.contains($0) }) { return true }
        if text.unicodeScalars.contains(where: { (0x0391...0x03C9).contains($0.value) }) { return true }
        // A number against a letter: 2x, x2 (a lost superscript).
        let characters = Array(text)
        return zip(characters, characters.dropFirst()).contains { a, b in
            (a.isNumber && b.isLetter) || (a.isLetter && b.isNumber)
        }
    }

    /// LaTeX read from a picture, as face text: display math.
    public static func displayMath(_ latex: String) -> String {
        let inner = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        return inner.isEmpty ? "" : "$$\(inner)$$"
    }

    /// `addition` added to a face: on a new line, so each piece stays its own paragraph.
    public static func appending(_ addition: String, to text: String) -> String {
        let piece = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !piece.isEmpty else { return text }
        return current.isEmpty ? piece : current + "\n" + piece
    }
}
