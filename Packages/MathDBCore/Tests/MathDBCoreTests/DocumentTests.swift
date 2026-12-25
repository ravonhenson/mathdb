import CoreGraphics
import Foundation
import Testing
@testable import MathDBCore

@Suite("Document")
struct DocumentTests {
    func run(_ kind: InkKind, _ content: String) -> NoteRun {
        NoteRun(kind: kind, content: content, bounds: .zero, strokeIndices: [0])
    }

    func line(_ id: Int, _ y: CGFloat, x: CGFloat = 80, width: CGFloat = 200, _ runs: [NoteRun]) -> NoteLine {
        NoteLine(id: id, bounds: rect(x, y, width, 24), strokeIndices: [id], mode: .auto, status: .recognized(runs))
    }

    @Test func proofDocument() {
        let lines = [
            line(0, 48, [run(.text, "Let"), run(.math, "\\epsilon>0"), run(.text, ", and choose 50% of")]),
            line(1, 88, [run(.math, "x=2")]),
            line(2, 118, [run(.math, "y=3")]),
            line(3, 208, x: 80, width: 120, [run(.math, "a^2")]),
            line(4, 208, x: 330, width: 150, [run(.math, "b^2")]),
            line(5, 248, x: 80, width: 120, [run(.text, "the first")]),
            line(6, 248, x: 330, width: 150, [run(.text, "the second")]),
        ]
        let layout = LayoutNode.stack([.line(0), .line(1), .line(2),
                                       .columns([.stack([.line(3), .line(5)]), .stack([.line(4), .line(6)])])])
        let document = NoteDocument(title: "Odd & even", lines: lines, layout: layout, page: .letter)
        #expect(document.texSource == #"""
        \documentclass{article}
        \usepackage[letterpaper,hmargin=1in]{geometry}
        \usepackage{amsmath,amssymb}
        \usepackage{parskip}

        \begin{document}

        \section*{Odd \& even}

        Let $\epsilon>0$, and choose 50\% of
        \begin{gather*}
        x=2 \\
        y=3
        \end{gather*}

        \noindent
        \begin{minipage}[t]{0.42\textwidth}
        \[ a^2 \]
        the first
        \end{minipage}\hfill
        \begin{minipage}[t]{0.53\textwidth}
        \[ b^2 \]
        the second
        \end{minipage}

        \end{document}

        """#)
        #expect(document.hasContent)
    }

    @Test func consecutiveProseLinesJoinOneParagraph() {
        let document = NoteDocument(lines: [line(0, 48, [run(.text, "Suppose f")]), line(1, 80, [run(.text, "is smooth.")])],
                                    page: .letter)
        #expect(document.parts == [.paragraph([.text("Suppose f"), .text("is smooth.")])])
    }

    @Test func placeholdersOnlyInPreview() {
        let lines = [NoteLine(id: 0, bounds: rect(80, 48, 100, 24), strokeIndices: [0], mode: .auto, status: .pending),
                     NoteLine(id: 1, bounds: rect(80, 88, 100, 24), strokeIndices: [1], mode: .auto,
                              status: .failed(.nothingRecognized(.math)))]
        let document = NoteDocument(lines: lines, page: .letter)
        #expect(!document.hasContent)
        #expect(document.renderJSON.contains("pending"))
        #expect(!document.renderJSON(includingPlaceholders: false).contains("pending"))
        #expect(!document.texSource.contains("pending"))
    }

    @Test func escaping() {
        #expect(NoteDocument.escapingLaTeX(#"50% of $5 & {x}_1 ~ ^ \"#)
                == #"50\% of \$5 \& \{x\}\_1 \textasciitilde{} \textasciicircum{} \textbackslash{}"#)
    }

    @Test func readingIsPlacedOnThePage() {
        let reading = LineReading.runs([RunReading(kind: .text, content: "Let", strokes: [0]),
                                        RunReading(kind: .math, content: "x", strokes: [1, 2])])
        let bounds = [10: rect(0, 0, 10, 10), 11: rect(20, 0, 5, 5), 12: rect(30, 0, 5, 12)]
        let status = NoteLine.Status(reading, strokeIndices: [10, 11, 12]) { bounds[$0]! }
        #expect(status == .recognized([NoteRun(kind: .text, content: "Let", bounds: rect(0, 0, 10, 10), strokeIndices: [10]),
                                       NoteRun(kind: .math, content: "x", bounds: rect(20, 0, 15, 12), strokeIndices: [11, 12])]))
    }

    @Test func readingsRoundTripThroughJSON() throws {
        let readings: [LineReading] = [.runs([RunReading(kind: .math, content: "x", strokes: [0])]),
                                       .failed(.tooLong(points: 1, limit: 2)), .failed(.nothingRecognized(.text))]
        let data = try JSONEncoder().encode(readings)
        #expect(try JSONDecoder().decode([LineReading].self, from: data) == readings)
    }
}
