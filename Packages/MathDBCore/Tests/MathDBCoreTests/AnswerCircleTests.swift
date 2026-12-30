import Foundation
import Testing
@testable import MathDBCore

struct AnswerCircleTests {
    /// A short stroke from a to b.
    func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> [SIMD2<Float>] {
        (0...10).map { a + (b - a) * Float($0) / 10 }
    }

    /// A hand-drawn circle: an ellipse, its ends `gap` radians apart.
    func circle(center c: SIMD2<Float>, rx: Float, ry: Float, gap: Float = 0.3) -> [SIMD2<Float>] {
        let steps = 40
        return (0...steps).map { i in
            let t = Float(i) / Float(steps) * (2 * .pi - gap)
            return c + SIMD2(rx * cosf(t), ry * sinf(t))
        }
    }

    /// "2x" written at (x, y): two short strokes.
    func word(at x: Float, _ y: Float) -> [[SIMD2<Float>]] {
        [line([x, y], [x + 20, y + 30]), line([x + 30, y], [x + 50, y + 30])]
    }

    @Test func circledAnswerIsFound() {
        let work = word(at: 0, 0)              // strokes 0, 1: the work
        let answer = word(at: 0, 100)          // strokes 2, 3: the answer
        let loop = circle(center: [25, 115], rx: 50, ry: 35)
        let found = AnswerCircle.find(in: work + answer + [loop])
        #expect(found == .init(loop: 4, enclosed: [2, 3]))
    }

    @Test func circleDrawnBeforeTheAnswerStillCounts() {
        let loop = circle(center: [25, 15], rx: 50, ry: 35)
        let found = AnswerCircle.find(in: [loop] + word(at: 0, 0))
        #expect(found == .init(loop: 0, enclosed: [1, 2]))
    }

    @Test func aZeroOrLetterOIsNotACircle() {
        // A small "0" encloses nothing.
        let zero = circle(center: [200, 15], rx: 8, ry: 14, gap: 0.1)
        #expect(AnswerCircle.find(in: word(at: 0, 0) + [zero]) == nil)
    }

    @Test func openArcAndStraightLinesAreNotCircles() {
        let arc = circle(center: [25, 15], rx: 50, ry: 35, gap: 3.5)   // about half a circle
        #expect(AnswerCircle.find(in: word(at: 0, 0) + [arc]) == nil)
        let underline = line([-10, 40], [70, 40])
        #expect(AnswerCircle.find(in: word(at: 0, 0) + [underline]) == nil)
    }

    @Test func aWideFlatCircleAroundALongLineCounts() {
        // "f'(x)=3x^2" is long and low: its circle is several times wider than tall.
        let long = (0..<8).map { i in line([Float(i) * 35, 0], [Float(i) * 35 + 25, 30]) }
        let loop = circle(center: [135, 15], rx: 175, ry: 40)
        #expect(AnswerCircle.find(in: long + [loop]) == .init(loop: 8, enclosed: Array(0..<8)))
    }

    @Test func theLastCircleWins() {
        let first = circle(center: [25, 15], rx: 50, ry: 35)
        let second = circle(center: [25, 115], rx: 50, ry: 35)
        let strokes = word(at: 0, 0) + word(at: 0, 100) + [first, second]
        #expect(AnswerCircle.find(in: strokes) == .init(loop: 5, enclosed: [2, 3]))
    }
}
