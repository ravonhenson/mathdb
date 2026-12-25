import CoreGraphics
import Foundation

/// Groups the strokes on a page into lines of math, top to bottom.
///
/// The recognizer was trained on single expressions, so it reads one line at a time
/// well but can't read a whole page. This does the splitting with geometry alone:
///
/// 1. A fraction bar joins the strokes just above and below it, so a numerator and
///    denominator stay on the bar's line even when written with generous space.
/// 2. Strokes whose vertical extents overlap (or nearly touch) form one line. Tall
///    strokes such as ∫, Σ, and parentheses pull everything they span into their line.
///
/// The result depends only on stroke bounds, so it is cheap to recompute on every change.
public enum LineSegmenter {
    /// Returns stroke indices for each line, top to bottom. Within a line, strokes are
    /// in drawing order.
    public static func segment(_ strokeBounds: [CGRect], page: PageGeometry) -> [[Int]] {
        let body = strokeBounds.indices.filter { !strokeBounds[$0].isNull && !strokeBounds[$0].isInfinite }

        var groups = UnionFind(count: strokeBounds.count)

        // Fraction bars: join strokes directly above or below that overlap the bar horizontally.
        let reach = page.lineSpacing * 0.35
        for bar in body where isBar(strokeBounds[bar], page: page) {
            let barBounds = strokeBounds[bar]
            for other in body where other != bar {
                let bounds = strokeBounds[other]
                let overlapsHorizontally = bounds.minX < barBounds.maxX && bounds.maxX > barBounds.minX
                let gap = max(bounds.minY - barBounds.maxY, barBounds.minY - bounds.maxY, 0)
                if overlapsHorizontally && gap <= reach {
                    groups.union(bar, other)
                }
            }
        }

        // Vertical overlap: sweep the groups top to bottom, merging any that overlap or
        // nearly touch. One pass is enough once the groups are sorted by their tops.
        var groupBounds: [Int: CGRect] = [:]
        for index in body {
            let root = groups.find(index)
            groupBounds[root] = groupBounds[root].map { $0.union(strokeBounds[index]) } ?? strokeBounds[index]
        }
        let tolerance = page.lineSpacing * 0.15
        var current: (root: Int, bottom: CGFloat)?
        for (root, bounds) in groupBounds.sorted(by: { $0.value.minY < $1.value.minY }) {
            if let line = current, bounds.minY <= line.bottom + tolerance {
                groups.union(line.root, root)
                current = (line.root, max(line.bottom, bounds.maxY))
            } else {
                current = (root, bounds.maxY)
            }
        }

        // Collect lines; `body` is in drawing order, so each line's strokes are too.
        var members: [Int: [Int]] = [:]
        for index in body {
            members[groups.find(index), default: []].append(index)
        }
        let lines = members.values.sorted { a, b in
            top(of: a, in: strokeBounds) < top(of: b, in: strokeBounds)
        }
        return lines
    }

    /// A long, flat stroke: a fraction bar (or a minus sign, which is harmless here).
    public static func isBar(_ bounds: CGRect, page: PageGeometry) -> Bool {
        bounds.width >= 3 * bounds.height
            && bounds.width >= page.lineSpacing * 0.4
            && bounds.height <= page.lineSpacing * 0.3
    }

    private static func top(of strokes: [Int], in bounds: [CGRect]) -> CGFloat {
        strokes.map { bounds[$0].minY }.min() ?? 0
    }
}

/// Disjoint sets over `0..<count`, with path compression.
public struct UnionFind {
    private var parent: [Int]

    public init(count: Int) {
        parent = Array(0..<count)
    }

    public mutating func find(_ element: Int) -> Int {
        var root = element
        while parent[root] != root {
            root = parent[root]
        }
        var node = element
        while parent[node] != root {
            (parent[node], node) = (root, parent[node])
        }
        return root
    }

    public mutating func union(_ a: Int, _ b: Int) {
        let rootA = find(a)
        let rootB = find(b)
        if rootA != rootB {
            parent[rootB] = rootA
        }
    }
}
