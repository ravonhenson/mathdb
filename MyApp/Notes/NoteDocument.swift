import CoreGraphics
import Foundation

/// One line of handwriting on a note page and what the recognizer made of it.
nonisolated struct NoteLine: Identifiable, Equatable {
    enum Status: Equatable {
        case pending
        case recognized(String)
        case failed(String)
    }

    /// Position on the page, counting from 0 at the top.
    let id: Int
    /// The line's ink bounds, in page coordinates.
    let bounds: CGRect
    /// Indices into the drawing's strokes, in drawing order.
    let strokeIndices: [Int]
    var status: Status

    var latex: String? {
        if case .recognized(let latex) = status { latex } else { nil }
    }
}

/// Turns recognized lines into a LaTeX document.
///
/// Every line is display math for now, centered. Lines written one after another
/// form one block; leaving about a line's worth of space starts a new block, with
/// extra space before it.
///
/// The `.tex` source holds only recognized math. The preview also shows a
/// placeholder for each line that is still being read or couldn't be, so every
/// line on the page has a row in the preview.
nonisolated struct NoteDocument: Equatable {
    enum Entry: Equatable {
        case math(String)
        case pending
        /// A line that couldn't be read, with its number as shown on the page.
        case failed(number: Int)
    }

    struct Block: Equatable {
        var entries: [Entry]

        var mathLines: [String] {
            entries.compactMap { if case .math(let latex) = $0 { latex } else { nil } }
        }
    }

    let blocks: [Block]
    let page: PageGeometry

    /// True if there are no lines at all.
    var isEmpty: Bool { blocks.isEmpty }
    /// True if at least one line has been recognized, so the `.tex` has content.
    var hasMath: Bool { blocks.contains { !$0.mathLines.isEmpty } }

    init(lines: [NoteLine], page: PageGeometry) {
        self.page = page
        var blocks: [Block] = []
        var current: [Entry] = []
        var previousBottom: CGFloat?
        for line in lines {
            if let previousBottom, line.bounds.minY - previousBottom > page.lineSpacing * 0.9, !current.isEmpty {
                blocks.append(Block(entries: current))
                current = []
            }
            switch line.status {
            case .recognized(let latex):
                let trimmed = latex.trimmingCharacters(in: .whitespaces)
                current.append(trimmed.isEmpty ? .failed(number: line.id + 1) : .math(trimmed))
            case .pending:
                current.append(.pending)
            case .failed:
                current.append(.failed(number: line.id + 1))
            }
            previousBottom = line.bounds.maxY
        }
        if !current.isEmpty { blocks.append(Block(entries: current)) }
        self.blocks = blocks
    }

    /// A complete document that compiles with pdflatex.
    var texSource: String {
        var body: [String] = []
        for block in blocks {
            let lines = block.mathLines
            if lines.count == 1 {
                body.append("\\[ \(lines[0]) \\]")
            } else if lines.count > 1 {
                body.append("\\begin{gather*}\n" + lines.joined(separator: " \\\\\n") + "\n\\end{gather*}")
            }
        }
        return """
        \\documentclass{article}
        \\usepackage[letterpaper,hmargin=\(page.marginLaTeX)]{geometry}
        \\usepackage{amsmath,amssymb}

        \\begin{document}

        \(body.joined(separator: "\n\n"))

        \\end{document}

        """
    }

    /// The document body as one KaTeX display expression, for the in-app preview.
    var previewLaTeX: String {
        let rendered = blocks.map { block -> String in
            let rows = block.entries.map { entry -> String in
                switch entry {
                case .math(let latex):
                    latex
                case .pending:
                    #"\textcolor{gray}{\cdots}"#
                case .failed(let number):
                    #"\textcolor{red}{\text{(line \#(number): couldn't read)}}"#
                }
            }
            return rows.count == 1 ? rows[0] : "\\begin{gathered}" + rows.joined(separator: " \\\\ ") + "\\end{gathered}"
        }
        guard rendered.count > 1 else { return rendered.first ?? "" }
        return "\\begin{gathered}" + rendered.joined(separator: " \\\\[1em] ") + "\\end{gathered}"
    }
}
