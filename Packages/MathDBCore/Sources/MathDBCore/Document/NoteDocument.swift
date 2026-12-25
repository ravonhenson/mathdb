import CoreGraphics
import Foundation

/// The LaTeX layer of a note: its recognized lines arranged as a document, following
/// the page's layout.
///
/// Lines that follow each other join up: prose lines (with any inline math) into one
/// paragraph, since a handwritten line break isn't a paragraph break, and display
/// equations into a centered group. Leaving about a line's worth of space starts a new
/// paragraph. Groups written side by side become columns, sized in proportion to how
/// much of the page each takes.
///
/// The `.tex` source holds only recognized content. The preview also shows a
/// placeholder for each line that is still being read or couldn't be, so every line
/// on the page appears in it. The exported PDF is rendered from the same structure.
public struct NoteDocument: Equatable, Sendable {
    public enum Inline: Equatable, Sendable {
        case text(String)
        case math(String)
    }

    public struct Column: Equatable, Sendable {
        /// Fraction of the text width.
        public var width: Double
        public var parts: [Part]
    }

    public indirect enum Part: Equatable, Sendable {
        case paragraph([Inline])
        case equations([String])
        case columns([Column])
        /// A paragraph break: a gap left on the page.
        case gap
        case pending
        /// A line that couldn't be read, with its number as shown on the page.
        case unreadable(line: Int)
    }

    public let title: String
    public let parts: [Part]
    public let page: PageGeometry

    /// True if there are no lines at all.
    public var isEmpty: Bool { parts.isEmpty }

    /// True if at least one line has been recognized, so the `.tex` and PDF have content.
    public var hasContent: Bool { Self.hasContent(parts) }

    /// - Parameter layout: How `lines` are arranged; `nil` stacks them top to bottom.
    public init(title: String = "", lines: [NoteLine], layout: LayoutNode? = nil, page: PageGeometry) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.page = page
        let root = layout ?? .stack(lines.indices.map { .line($0) })
        var parts: [Part] = []
        if !lines.isEmpty {
            Self.build(root, lines: lines, page: page, into: &parts)
        }
        while parts.last == .gap { parts.removeLast() }
        self.parts = parts
    }

    /// A document with the given parts, as for a card's faces (see `CardText`).
    public init(title: String = "", parts: [Part], page: PageGeometry = .letter) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.page = page
        self.parts = parts
    }

    // MARK: - Building

    private static func build(_ node: LayoutNode, lines: [NoteLine], page: PageGeometry, into parts: inout [Part]) {
        switch node {
        case .line(let index):
            append(lines[index], to: &parts)
        case .stack(let children):
            var previousBottom: CGFloat?
            for child in children {
                let bounds = Self.bounds(of: child, lines: lines)
                if let previousBottom, bounds.minY - previousBottom > page.lineSpacing * 0.9,
                   !parts.isEmpty, parts.last != .gap {
                    parts.append(.gap)
                }
                build(child, lines: lines, page: page, into: &parts)
                previousBottom = bounds.maxY
            }
        case .columns(let children):
            let widths = children.map { Self.bounds(of: $0, lines: lines).width }
            let total = max(widths.reduce(0, +), 1)
            let columns = zip(children, widths).map { child, width in
                var columnParts: [Part] = []
                build(child, lines: lines, page: page, into: &columnParts)
                // Leave room between columns; round so the LaTeX stays readable.
                let share = (Double(width / total) * 0.95 * 100).rounded() / 100
                return Column(width: max(share, 0.1), parts: columnParts)
            }
            parts.append(.columns(columns))
        }
    }

    private static func append(_ line: NoteLine, to parts: inout [Part]) {
        switch line.status {
        case .recognized(let runs):
            let runs = runs.filter { !$0.content.trimmingCharacters(in: .whitespaces).isEmpty }
            if runs.isEmpty {
                parts.append(.unreadable(line: line.id + 1))
            } else if runs.count == 1, runs[0].kind == .math {
                let latex = runs[0].content.trimmingCharacters(in: .whitespaces)
                if case .equations(let rows)? = parts.last {
                    parts[parts.count - 1] = .equations(rows + [latex])
                } else {
                    parts.append(.equations([latex]))
                }
            } else {
                let inlines: [Inline] = runs.map { run in
                    let content = run.content.trimmingCharacters(in: .whitespaces)
                    return run.kind == .math ? .math(content) : .text(content)
                }
                if case .paragraph(let previous)? = parts.last {
                    parts[parts.count - 1] = .paragraph(previous + inlines)
                } else {
                    parts.append(.paragraph(inlines))
                }
            }
        case .pending:
            parts.append(.pending)
        case .failed:
            parts.append(.unreadable(line: line.id + 1))
        }
    }

    public static func bounds(of node: LayoutNode, lines: [NoteLine]) -> CGRect {
        let indices = node.lineIndices
        guard let first = indices.first else { return .zero }
        return indices.dropFirst().reduce(lines[first].bounds) { $0.union(lines[$1].bounds) }
    }

    private static func hasContent(_ parts: [Part]) -> Bool {
        parts.contains { part in
            switch part {
            case .paragraph, .equations: true
            case .columns(let columns): columns.contains { hasContent($0.parts) }
            case .gap, .pending, .unreadable: false
            }
        }
    }

    /// Joins inline pieces with spaces, except before closing punctuation.
    public static func joinInlines(_ pieces: [String]) -> String {
        var output = ""
        for piece in pieces where !piece.isEmpty {
            if !output.isEmpty && !Self.startsWithClosingPunctuation(piece) {
                output += " "
            }
            output += piece
        }
        return output
    }

    private static func startsWithClosingPunctuation(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        return ",.;:!?)".contains(first)
    }

    // MARK: - LaTeX

    /// A complete document that compiles with pdflatex.
    public var texSource: String {
        let heading = title.isEmpty ? "" : "\\section*{\(Self.escapingLaTeX(title))}\n\n"
        return """
        \\documentclass{article}
        \\usepackage[letterpaper,hmargin=\(page.marginLaTeX)]{geometry}
        \\usepackage{amsmath,amssymb}
        \\usepackage{parskip}

        \\begin{document}

        \(heading)\(Self.tex(parts))

        \\end{document}

        """
    }

    private static func tex(_ parts: [Part]) -> String {
        var lines: [String] = []
        for part in parts {
            switch part {
            case .paragraph(let inlines):
                lines.append(joinInlines(inlines.map { inline in
                    switch inline {
                    case .text(let text): escapingLaTeX(text)
                    case .math(let latex): "$\(latex)$"
                    }
                }))
            case .equations(let rows) where rows.count == 1:
                lines.append("\\[ \(rows[0]) \\]")
            case .equations(let rows):
                lines.append("\\begin{gather*}\n" + rows.joined(separator: " \\\\\n") + "\n\\end{gather*}")
            case .columns(let columns):
                let boxes = columns.map { column in
                    "\\begin{minipage}[t]{\(column.width)\\textwidth}\n\(tex(column.parts))\n\\end{minipage}"
                }
                lines.append("\\noindent\n" + boxes.joined(separator: "\\hfill\n"))
            case .gap:
                lines.append("")  // a blank line: new paragraph
            case .pending, .unreadable:
                continue
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Escapes LaTeX's special characters in prose.
    public static func escapingLaTeX(_ text: String) -> String {
        var output = ""
        for character in text {
            switch character {
            case "\\": output += "\\textbackslash{}"
            case "&", "%", "$", "#", "_", "{", "}": output += "\\\(character)"
            case "~": output += "\\textasciitilde{}"
            case "^": output += "\\textasciicircum{}"
            default: output.append(character)
            }
        }
        return output
    }

    // MARK: - Rendering

    /// The document as JSON for `DocumentScript`'s `renderDocument`, which typesets
    /// it with KaTeX for the preview and the PDF.
    public var renderJSON: String { renderJSON(includingPlaceholders: true) }

    /// The JSON for rendering, optionally without placeholders for unread lines (as in
    /// the exported PDF, which shows only recognized content).
    public func renderJSON(includingPlaceholders: Bool) -> String {
        let document = RenderDocument(title: title,
                                      parts: Self.renderParts(parts, includingPlaceholders: includingPlaceholders))
        guard let data = try? JSONEncoder().encode(document) else { return #"{"title":"","parts":[]}"# }
        return String(decoding: data, as: UTF8.self)
    }

    private struct RenderDocument: Encodable {
        var title: String
        var parts: [RenderPart]
    }

    private struct RenderPart: Encodable {
        var kind: String
        var inlines: [RenderInline]?
        var rows: [String]?
        var columns: [RenderColumn]?
        var line: Int?
    }

    private struct RenderInline: Encodable {
        var kind: String
        var text: String
    }

    private struct RenderColumn: Encodable {
        var width: Double
        var parts: [RenderPart]
    }

    private static func renderParts(_ parts: [Part], includingPlaceholders: Bool) -> [RenderPart] {
        parts.compactMap { part in
            switch part {
            case .paragraph(let inlines):
                RenderPart(kind: "paragraph", inlines: inlines.map { inline in
                    switch inline {
                    case .text(let text): RenderInline(kind: "text", text: text)
                    case .math(let latex): RenderInline(kind: "math", text: latex)
                    }
                })
            case .equations(let rows):
                RenderPart(kind: "equations", rows: rows)
            case .columns(let columns):
                RenderPart(kind: "columns", columns: columns.map { column in
                    RenderColumn(width: column.width,
                                 parts: renderParts(column.parts, includingPlaceholders: includingPlaceholders))
                })
            case .gap:
                RenderPart(kind: "gap")
            case .pending:
                includingPlaceholders ? RenderPart(kind: "pending") : nil
            case .unreadable(let line):
                includingPlaceholders ? RenderPart(kind: "unreadable", line: line) : nil
            }
        }
    }
}
