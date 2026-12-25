import CoreGraphics
import XCTest
@testable import MathDBCore

/// Timing for the work done on every stroke. Run with `swift test -c release --filter Benchmarks`;
/// budgets are in `docs/ARCHITECTURE.md`.
final class Benchmarks: XCTestCase {
    /// A synthetic page: `strokes` word-sized strokes in 25-stroke lines, with a column split
    /// every fourth line.
    static func page(strokes: Int) -> (bounds: [CGRect], points: [[SIMD2<Float>]]) {
        var bounds: [CGRect] = []
        var points: [[SIMD2<Float>]] = []
        for index in 0..<strokes {
            let line = index / 25
            let position = index % 25
            let column: CGFloat = line % 4 == 3 && position >= 12 ? 120 : 0
            let x = 40 + CGFloat(position) * 20 + column
            let y = 40 + CGFloat(line) * 40
            bounds.append(CGRect(x: x, y: y, width: 14, height: 22))
            points.append((0..<40).map { step in
                SIMD2(Float(x) + Float(step % 14), Float(y) + Float(step) * 0.5)
            })
        }
        return (bounds, points)
    }

    func testLayout2000Strokes() {
        let page = Self.page(strokes: 2000)
        measure { _ = LayoutAnalyzer.analyze(page.bounds, page: .letter) }
    }

    func testLineKeys2000Strokes() {
        let page = Self.page(strokes: 2000)
        let prints = page.points.map(StrokePrint.init(points:))
        let lines = LayoutAnalyzer.analyze(page.bounds, page: .letter).lines
        measure {
            for line in lines {
                _ = LineKey(strokes: line.map { prints[$0] }, modes: line.map { _ in .auto }, recognizerVersion: "v1")
            }
        }
    }

    func testStrokePrints2000Strokes() {
        let page = Self.page(strokes: 2000)
        measure { _ = page.points.map(StrokePrint.init(points:)) }
    }
}
