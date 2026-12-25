import Testing
@testable import MathDBCore

@Suite("Line keys")
struct LineKeyTests {
    let a: [SIMD2<Float>] = [SIMD2(10, 10), SIMD2(12, 14), SIMD2(15, 20)]
    let b: [SIMD2<Float>] = [SIMD2(30, 10), SIMD2(30, 22)]

    func key(_ strokes: [[SIMD2<Float>]], offset: SIMD2<Float> = .zero, modes: [InkMode]? = nil,
             version: String = "v1") -> LineKey {
        let prints = strokes.map { StrokePrint(points: $0.map { $0 + offset }) }
        return LineKey(strokes: prints, modes: modes ?? Array(repeating: .auto, count: strokes.count),
                       recognizerVersion: version)
    }

    @Test func sameInkSameKey() {
        #expect(key([a, b]) == key([a, b]))
    }

    @Test func movingALineKeepsItsKey() {
        #expect(key([a, b]) == key([a, b], offset: SIMD2(123.5, -40.25)))
    }

    @Test func changesInInkModesOrVersionChangeTheKey() {
        let base = key([a, b])
        #expect(base != key([a]))
        #expect(base != key([b, a]))
        #expect(base != key([a, b.map { $0 + SIMD2(5, 0) }]))  // one stroke moved within the line
        #expect(base != key([a, b], modes: [.auto, .math]))
        #expect(base != key([a, b], version: "v2"))
    }

    @Test func keyIsStableAcrossRuns() {
        // A fixed value: if this changes, saved readings in every note stop matching.
        #expect(key([a, b]).value == 17_704_046_120_759_948_101)
        #expect(StrokePrint(points: a).fingerprint == StrokePrint(points: a.map { $0 + SIMD2(7, 7) }).fingerprint)
    }

    @Test func modeMajority() {
        #expect(InkMode.majority(of: [.auto, .auto]) == .auto)
        #expect(InkMode.majority(of: [.text, .math, .math, .auto]) == .math)
        #expect(InkMode.majority(of: [.text, .auto]) == .text)
    }
}
