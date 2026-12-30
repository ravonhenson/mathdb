/// Finds an answer circled on a page of work: a stroke that closes into a loop around
/// other strokes, as you'd circle an answer on paper.
public enum AnswerCircle {
    public struct Found: Equatable, Sendable {
        /// The loop itself.
        public let loop: Int
        /// The strokes inside it: the answer.
        public let enclosed: [Int]
    }

    /// The last loop drawn around other strokes, if any. Strokes are point lists in drawing
    /// order. A loop's ends must come back near each other (a hand-drawn circle rarely
    /// closes exactly), and a stroke counts as inside when most of its points are.
    public static func find(in strokes: [[SIMD2<Float>]]) -> Found? {
        for index in strokes.indices.reversed() {
            let loop = strokes[index]
            guard isClosedLoop(loop) else { continue }
            let enclosed = strokes.indices.filter { other in
                other != index && !strokes[other].isEmpty && fractionInside(strokes[other], loop) >= 0.8
            }
            if !enclosed.isEmpty { return Found(loop: index, enclosed: enclosed) }
        }
        return nil
    }

    static func isClosedLoop(_ points: [SIMD2<Float>]) -> Bool {
        guard points.count >= 8, let first = points.first, let last = points.last else { return false }
        let (lo, hi) = bounds(points)
        let size = max(hi.x - lo.x, hi.y - lo.y)
        guard size >= 24, min(hi.x - lo.x, hi.y - lo.y) >= 12 else { return false }
        var length: Float = 0
        for i in 1..<points.count { length += distance(points[i - 1], points[i]) }
        // Goes most of the way round: an ellipse's perimeter is about 1.57 × (width +
        // height), whatever its shape, and a half circle or a line is well short of 1.3 ×.
        // Its ends meet within a third of its size.
        let width = hi.x - lo.x, height = hi.y - lo.y
        return length >= (width + height) * 1.3 && distance(first, last) <= size * 0.35
    }

    static func fractionInside(_ points: [SIMD2<Float>], _ polygon: [SIMD2<Float>]) -> Float {
        let inside = points.filter { contains(polygon, $0) }.count
        return Float(inside) / Float(points.count)
    }

    /// Even-odd point in polygon; the polygon is closed from its last point to its first.
    static func contains(_ polygon: [SIMD2<Float>], _ p: SIMD2<Float>) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    static func bounds(_ points: [SIMD2<Float>]) -> (SIMD2<Float>, SIMD2<Float>) {
        points.dropFirst().reduce((points[0], points[0])) { (pointwiseMin($0.0, $1), pointwiseMax($0.1, $1)) }
    }

    static func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let d = a - b
        return (d * d).sum().squareRoot()
    }
}
