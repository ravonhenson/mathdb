import Foundation
import Testing
@testable import MathDBCore

@Suite("Handwriting samples")
struct SampleTests {
    private func sample(label: String = "x^{2}<1 & y", strokes: [[HandwritingSample.Point]]? = nil) -> HandwritingSample {
        HandwritingSample(id: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!,
                          createdAt: Date(timeIntervalSince1970: 0), source: .correction, kind: .math,
                          label: label, recognized: "x^{2}", recognizerVersion: "v1",
                          strokes: strokes ?? [[.init(x: 0, y: 0, t: 0), .init(x: 1.5, y: 2.25, t: 0.0125)],
                                               [], [.init(x: 3, y: 4, t: 0.5)]])
    }

    /// Reads InkML the way `ml/inkml.py` does: annotations by type, and each trace split
    /// on "," into points whose first two numbers are x and y.
    private func parse(_ xml: String) throws -> (annotations: [String: String], traces: [[[Double]]]) {
        final class Reader: NSObject, XMLParserDelegate {
            var annotations: [String: String] = [:]
            var traces: [String] = []
            var type: String?
            var text = ""
            var inTrace = false
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                        qualifiedName: String?, attributes: [String: String] = [:]) {
                text = ""
                if name == "annotation" { type = attributes["type"] }
                inTrace = name == "trace"
            }
            func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
            func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
                if name == "annotation", let type { annotations[type] = text }
                if name == "trace" { traces.append(text) }
                type = nil
            }
        }
        let reader = Reader()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = reader
        #expect(parser.parse(), "InkML is well-formed: \(parser.parserError.map(String.init(describing:)) ?? "")")
        let traces = reader.traces.map { trace in
            trace.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",").map { point in
                point.split(separator: " ").compactMap { Double($0) }
            }
        }
        return (reader.annotations, traces)
    }

    @Test func inkMLKeepsLabelAndStrokes() throws {
        let parsed = try parse(sample().inkML)
        #expect(parsed.annotations["normalizedLabel"] == "x^{2}<1 & y")
        #expect(parsed.annotations["label"] == "x^{2}<1 & y")
        #expect(parsed.annotations["kind"] == "math")
        #expect(parsed.annotations["source"] == "correction")
        #expect(parsed.annotations["recognized"] == "x^{2}")
        #expect(parsed.annotations["sampleId"] == "6F9619FF-8B86-D011-B42D-00C04FC964FF")
        // The empty stroke has no trace: the Python reader can't parse an empty one.
        #expect(parsed.traces == [[[0, 0, 0], [1.5, 2.25, 0.013]], [[3, 4, 0.5]]])
    }

    @Test func inkMLEscapesMarkup() {
        let xml = sample(label: #"a<b>"c"&d"#).inkML
        #expect(xml.contains("a&lt;b&gt;&quot;c&quot;&amp;d"))
        #expect(!xml.contains(#"a<b>"#))
    }

    @Test func numbersAreShortAndPOSIX() {
        #expect(HandwritingSample.number(1.5, 2) == "1.5")
        #expect(HandwritingSample.number(2, 2) == "2")
        #expect(HandwritingSample.number(-0.001, 2) == "0")
        #expect(HandwritingSample.number(0.12345, 3) == "0.123")
    }

    @Test func normalizedStartsAtZero() {
        let strokes: [[HandwritingSample.Point]] = [[.init(x: 100, y: 50, t: 10)], [], [.init(x: 90, y: 70, t: 11)]]
        let normalized = HandwritingSample.normalized(strokes)
        #expect(normalized == [[.init(x: 10, y: 0, t: 0)], [.init(x: 0, y: 20, t: 1)]])
        #expect(HandwritingSample.normalized([[], []]).isEmpty)
    }

    @Test func codableRoundTrip() throws {
        let original = sample()
        let decoded = try JSONDecoder().decode(HandwritingSample.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
        #expect(original.pointCount == 3)
        #expect(original.inkMLFileName == "6f9619ff-8b86-d011-b42d-00c04fc964ff.inkml")
    }
}

@Suite("Line corrections")
struct LineCorrectionTests {
    private func runs(_ text: String, _ kind: InkKind = .math, previous: [RunReading] = [],
                      lefts: [Double] = [0, 10, 20, 30]) -> [RunReading]? {
        try? LineCorrection.runs(from: text, defaultKind: kind, previous: previous, strokeLefts: lefts).get()
    }

    @Test func mathLineTakesLaTeX() {
        let result = runs("  3x^{2} ")
        #expect(result == [RunReading(kind: .math, content: "3x^{2}", strokes: [0, 1, 2, 3])])
    }

    @Test func dollarsAroundAWholeLineAreMath() {
        #expect(runs("$$x=4$$", .text)?.map(\.kind) == [.math])
        #expect(runs("$$x=4$$", .text)?.first?.content == "x=4")
        #expect(runs("$x=4$", .text)?.map(\.kind) == [.math])
    }

    @Test func textLineWithoutDollarsIsText() {
        #expect(runs("slope", .text) == [RunReading(kind: .text, content: "slope", strokes: [0, 1, 2, 3])])
    }

    @Test func inlineMathSplitsIntoRuns() {
        let result = runs("Let $x=4$ be", .text)
        #expect(result?.map(\.kind) == [.text, .math, .text])
        #expect(result?.map(\.content) == ["Let", "x=4", "be"])
    }

    @Test func sameShapeKeepsStrokes() {
        let previous = [RunReading(kind: .text, content: "Lot", strokes: [0, 2]),
                        RunReading(kind: .math, content: "x=1", strokes: [1, 3])]
        let result = runs("Let $x=4$", .text, previous: previous)
        #expect(result == [RunReading(kind: .text, content: "Let", strokes: [0, 2]),
                           RunReading(kind: .math, content: "x=4", strokes: [1, 3])])
    }

    @Test func newShapeSharesStrokesLeftToRight() {
        // Strokes listed out of order: by left edge they are 1, 3, 0, 2.
        let result = runs("ab $c$", .text, previous: [RunReading(kind: .text, content: "abc", strokes: [0, 1, 2, 3])],
                          lefts: [20, 0, 30, 10])
        #expect(result?.map(\.kind) == [.text, .math])
        #expect(result?[0].strokes == [1, 3, 0].sorted())
        #expect(result?[1].strokes == [2])
    }

    @Test func everyRunGetsAStroke() {
        let groups = LineCorrection.share(strokeLefts: [0, 10], among: [5, 1, 1])
        #expect(groups.count == 3)
        #expect(groups.allSatisfy { !$0.isEmpty })
        #expect(LineCorrection.share(strokeLefts: [0, 1, 2, 3, 4], among: [1, 1, 1]).allSatisfy { !$0.isEmpty })
    }

    @Test func problems() {
        #expect(throws: LineCorrection.Problem.empty) {
            try LineCorrection.runs(from: "  ", defaultKind: .math, previous: [], strokeLefts: [0]).get()
        }
        #expect(throws: LineCorrection.Problem.empty) {
            try LineCorrection.runs(from: "$ $", defaultKind: .math, previous: [], strokeLefts: [0]).get()
        }
        #expect(throws: LineCorrection.Problem.unbalancedDollars) {
            try LineCorrection.runs(from: "Let $x=4", defaultKind: .text, previous: [], strokeLefts: [0]).get()
        }
    }

    @Test func textAndKind() {
        let mixed = [RunReading(kind: .text, content: "Let", strokes: [0]), RunReading(kind: .math, content: "x=4", strokes: [1])]
        #expect(LineCorrection.text(of: mixed) == "Let $x=4$")
        #expect(LineCorrection.kind(of: mixed) == .mixed)
        #expect(LineCorrection.kind(of: [mixed[1]]) == .math)
        #expect(LineCorrection.text(of: [mixed[1]]) == "x=4")
    }
}
