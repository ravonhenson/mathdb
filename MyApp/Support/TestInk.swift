#if DEBUG
import Foundation
import PencilKit

/// Real handwriting for scenarios: lines stitched from MathWriting glyphs by
/// `tools/make_test_ink.py`, each checked to read correctly with the trained model.
enum TestInk {
    private struct File: Decodable {
        /// Line name → strokes → points as [x, y, seconds], baseline at y = 0.
        let lines: [String: [[[Double]]]]
    }

    private static let lines: [String: [[[Double]]]] = {
        guard let url = Bundle.main.url(forResource: "ink-fixtures", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        return file.lines
    }()

    static var names: [String] { lines.keys.sorted() }

    /// How wide a line's ink is, to place another after it on the same line.
    static func width(of name: String) -> CGFloat {
        let xs = (lines[name] ?? []).flatMap { $0.map { $0[0] } }
        guard let minX = xs.min(), let maxX = xs.max() else { return 0 }
        return maxX - minX
    }

    /// The named lines written one under another, the first baseline at `top`.
    static func drawing(_ names: [String], top: CGFloat = 110, spacing: CGFloat = 90, x: CGFloat = 0) -> PKDrawing {
        let ink = PKInk(.pen, color: .black)
        var strokes: [PKStroke] = []
        let start = Date.now.addingTimeInterval(Double.random(in: 0..<1000))
        for (row, name) in names.enumerated() {
            guard let line = lines[name] else {
                print("SCENARIO ERROR missing ink fixture \(name)")
                continue
            }
            let baseline = top + CGFloat(row) * spacing
            for points in line {
                let strokePoints = points.map { p in
                    PKStrokePoint(location: CGPoint(x: x + p[0], y: baseline + p[1]), timeOffset: p[2],
                                  size: CGSize(width: 2.5, height: 2.5), opacity: 1, force: 1,
                                  azimuth: 0, altitude: .pi / 2)
                }
                let path = PKStrokePath(controlPoints: strokePoints,
                                        creationDate: start.addingTimeInterval(Double(strokes.count) * 0.01))
                strokes.append(PKStroke(ink: ink, path: path))
            }
        }
        return PKDrawing(strokes: strokes)
    }

    /// A hand-drawn circle around `rect`, as you'd circle an answer: an ellipse a little
    /// bigger than it whose ends don't quite meet.
    static func loop(around rect: CGRect) -> PKStroke {
        // An ellipse through the corners of the box around the ink, as a hand does.
        let box = rect.insetBy(dx: -rect.width * 0.21 - 12, dy: -rect.height * 0.21 - 12)
        let steps = 48
        let points = (0...steps).map { i -> PKStrokePoint in
            let t = Double(i) / Double(steps) * (2 * .pi - 0.25) - .pi / 2
            let location = CGPoint(x: box.midX + box.width / 2 * cos(t), y: box.midY + box.height / 2 * sin(t))
            return PKStrokePoint(location: location, timeOffset: Double(i) * 0.012, size: CGSize(width: 2.5, height: 2.5),
                                 opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now))
    }
}
#endif
