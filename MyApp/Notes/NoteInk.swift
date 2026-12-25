import CoreGraphics
import Foundation
import MathDBCore
import PencilKit

/// Identifies a stroke across edits, moves, undo, and saving, so its mode stays with it.
///
/// PencilKit strokes have no identifier; their creation time and random seed are set
/// once when drawn and survive transforms and serialization.
nonisolated struct StrokeID: Hashable, Codable, Sendable {
    let created: TimeInterval
    let seed: UInt32

    init(_ stroke: PKStroke) {
        created = stroke.path.creationDate.timeIntervalSinceReferenceDate
        seed = stroke.randomSeed
    }
}

/// The ink on a page at one moment, with each stroke's derived data, all parallel to
/// `strokes`. Taken once per change and passed along, rather than asking PencilKit for
/// `drawing.strokes` (which builds a new array on every access) again and again.
nonisolated struct InkSnapshot: Sendable {
    let strokes: [PKStroke]
    let ids: [StrokeID]
    let bounds: [CGRect]
    let prints: [StrokePrint]
    /// Each stroke's points in page coordinates, as the math reader takes them.
    let points: [[SIMD2<Float>]]

    static let empty = InkSnapshot(strokes: [], ids: [], bounds: [], prints: [], points: [])

    var isEmpty: Bool { strokes.isEmpty }
}

/// Builds `InkSnapshot`s, caching each stroke's derived data by its identity and
/// position, so a change to one stroke doesn't recompute every other stroke's.
///
/// Fingerprinting all points on a 2,000-stroke page takes about 2 ms in release builds
/// (see the package's Benchmarks); with this cache, only new or moved strokes pay it.
final class InkIndex {
    private struct Key: Hashable {
        let id: StrokeID
        let transform: [CGFloat]
        let pointCount: Int

        init(_ stroke: PKStroke, id: StrokeID) {
            self.id = id
            let t = stroke.transform
            transform = [t.a, t.b, t.c, t.d, t.tx, t.ty]
            pointCount = stroke.path.count
        }
    }

    private struct Features {
        let bounds: CGRect
        let print: StrokePrint
        let points: [SIMD2<Float>]
    }

    private var cache: [Key: Features] = [:]

    func snapshot(of drawing: PKDrawing) -> InkSnapshot {
        Log.measure("snapshot") {
            let strokes = drawing.strokes
            var ids: [StrokeID] = []
            var bounds: [CGRect] = []
            var prints: [StrokePrint] = []
            var points: [[SIMD2<Float>]] = []
            ids.reserveCapacity(strokes.count)
            bounds.reserveCapacity(strokes.count)
            prints.reserveCapacity(strokes.count)
            points.reserveCapacity(strokes.count)
            var used = Set<Key>()
            for stroke in strokes {
                let id = StrokeID(stroke)
                let key = Key(stroke, id: id)
                let features: Features
                if let cached = cache[key] {
                    features = cached
                } else {
                    let strokePoints = InkFeatures.points(of: stroke)
                    features = Features(bounds: stroke.renderBounds, print: StrokePrint(points: strokePoints),
                                        points: strokePoints)
                    cache[key] = features
                }
                used.insert(key)
                ids.append(id)
                bounds.append(features.bounds)
                prints.append(features.print)
                points.append(features.points)
            }
            // Keep recently removed strokes (undo may bring them back), but not forever.
            if cache.count > 2 * strokes.count + 256 {
                cache = cache.filter { used.contains($0.key) }
            }
            return InkSnapshot(strokes: strokes, ids: ids, bounds: bounds, prints: prints, points: points)
        }
    }
}
