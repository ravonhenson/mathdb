import Foundation

/// One line of the user's handwriting with the text it really says, saved (only with the
/// user's consent) to train the recognizers on their own writing.
///
/// The text comes from the user, never from a guess: a reading they fixed, a reading
/// they confirmed, or a study answer that was checked correct. Nothing else is kept:
/// no note title, no card, no device or account details.
public struct HandwritingSample: Codable, Identifiable, Equatable, Sendable {
    /// How the user told us what the ink says.
    public enum Source: String, Codable, Sendable, CaseIterable {
        /// The user typed the right reading.
        case correction
        /// The user said the reading was right.
        case confirmation
        /// A written study answer that was checked correct.
        case studyAnswer
    }

    /// What the label is: LaTeX (`math`), plain text, or text with `$…$` inline math.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case math, text, mixed
    }

    /// A pen position: x and y in points, relative to the ink's top-left corner, and t in
    /// seconds since the first stroke began.
    public struct Point: Codable, Equatable, Sendable {
        public var x: Float
        public var y: Float
        public var t: Float

        public init(x: Float, y: Float, t: Float) {
            self.x = x
            self.y = y
            self.t = t
        }
    }

    public var id: UUID
    public var createdAt: Date
    public var source: Source
    public var kind: Kind
    /// What the ink says.
    public var label: String
    /// What the recognizer read, if it read anything.
    public var recognized: String?
    /// The recognizer that read it, so samples can be grouped by model.
    public var recognizerVersion: String
    /// The strokes, in writing order.
    public var strokes: [[Point]]

    public init(id: UUID = UUID(), createdAt: Date = .now, source: Source, kind: Kind, label: String,
                recognized: String?, recognizerVersion: String, strokes: [[Point]]) {
        self.id = id
        self.createdAt = createdAt
        self.source = source
        self.kind = kind
        self.label = label
        self.recognized = recognized
        self.recognizerVersion = recognizerVersion
        self.strokes = strokes
    }

    /// Strokes moved so the ink's top-left corner is (0, 0) and time starts at 0.
    /// Empty strokes are dropped.
    public static func normalized(_ strokes: [[Point]]) -> [[Point]] {
        let kept = strokes.filter { !$0.isEmpty }
        let all = kept.flatMap { $0 }
        guard let first = all.first else { return [] }
        let minX = all.reduce(first.x) { min($0, $1.x) }
        let minY = all.reduce(first.y) { min($0, $1.y) }
        let minT = all.reduce(first.t) { min($0, $1.t) }
        return kept.map { stroke in stroke.map { Point(x: $0.x - minX, y: $0.y - minY, t: $0.t - minT) } }
    }

    /// The number of points in all strokes.
    public var pointCount: Int { strokes.reduce(0) { $0 + $1.count } }
}

// MARK: - InkML

extension HandwritingSample {
    /// The sample as an InkML document, in the layout of the MathWriting dataset that
    /// `ml/inkml.py` reads: one `<trace>` per stroke as `x y t` triples, and the label in
    /// both `label` and `normalizedLabel` annotations. The other annotations say where
    /// the sample came from; the training code ignores them.
    public var inkML: String {
        var lines = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<ink xmlns="http://www.w3.org/2003/InkML">"#,
        ]
        func annotation(_ type: String, _ value: String) {
            lines.append(#"<annotation type="\#(type)">\#(Self.escaped(value))</annotation>"#)
        }
        annotation("label", label)
        annotation("normalizedLabel", label)
        annotation("sampleId", id.uuidString)
        annotation("splitTagOriginal", "own")
        annotation("kind", kind.rawValue)
        annotation("source", source.rawValue)
        if let recognized { annotation("recognized", recognized) }
        annotation("recognizerVersion", recognizerVersion)
        annotation("createdAt", createdAt.formatted(.iso8601))
        for stroke in strokes where !stroke.isEmpty {
            let points = stroke.map { "\(Self.number($0.x, 2)) \(Self.number($0.y, 2)) \(Self.number($0.t, 3))" }
            lines.append("<trace>\(points.joined(separator: ","))</trace>")
        }
        lines.append("</ink>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The file name for the sample's InkML in an export.
    public var inkMLFileName: String { "\(id.uuidString.lowercased()).inkml" }

    static func escaped(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            default: output.append(character)
            }
        }
        return output
    }

    /// A number with at most `places` decimals and no trailing zeros, in the POSIX format.
    static func number(_ value: Float, _ places: Int) -> String {
        var text = String(format: "%.\(places)f", Double(value))
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
}
