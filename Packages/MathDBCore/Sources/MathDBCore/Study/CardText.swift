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
                    case .math(let latex): latex
                    }
                })
            case .equations(let rows): rows.joined(separator: "  ")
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
}
