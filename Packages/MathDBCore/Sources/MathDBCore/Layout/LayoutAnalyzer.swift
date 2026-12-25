import CoreGraphics
import Foundation

/// The arrangement of a note page: lines stacked top to bottom, and groups of lines
/// side by side. Lines are referenced by index, in reading order.
public indirect enum LayoutNode: Equatable, Sendable {
    case line(Int)
    /// Top to bottom.
    case stack([LayoutNode])
    /// Left to right; each column is read in full before the next.
    case columns([LayoutNode])

    /// The line indices under this node, in reading order.
    public var lineIndices: [Int] {
        switch self {
        case .line(let index): [index]
        case .stack(let children), .columns(let children): children.flatMap(\.lineIndices)
        }
    }
}

/// Finds a page's layout from stroke bounds alone, with recursive cuts (as in classic
/// document layout analysis):
///
/// 1. Group the strokes into rows by vertical overlap (`LineSegmenter`).
/// 2. Split each row at wide vertical gutters, much wider than a word gap. A row with
///    a gutter becomes side-by-side cells, and each cell is laid out again the same way.
/// 3. Consecutive rows whose gutters line up merge into true columns, so an equation
///    with its description below, next to another such pair, reads column by column.
///
/// The result only depends on stroke bounds, so it's cheap to recompute on every change.
public enum LayoutAnalyzer {
    public struct Result: Equatable, Sendable {
        /// Stroke indices for each line, in reading order. Within a line, in drawing order.
        public var lines: [[Int]]
        /// The arrangement of `lines`, or `nil` for an empty page.
        public var root: LayoutNode?
    }

    public static func analyze(_ strokeBounds: [CGRect], page: PageGeometry) -> Result {
        let valid = strokeBounds.indices.filter { !strokeBounds[$0].isNull && !strokeBounds[$0].isInfinite }
        guard !valid.isEmpty else { return Result(lines: [], root: nil) }
        let tree = layout(valid, strokeBounds, page)
        var lines: [[Int]] = []
        let root = number(tree, &lines)
        return Result(lines: lines, root: root)
    }

    /// The minimum gutter between side-by-side groups: far wider than a gap between words.
    public static func columnGap(rowHeight: CGFloat, page: PageGeometry) -> CGFloat {
        max(page.lineSpacing * 1.5, rowHeight * 0.8)
    }

    // MARK: - Building the tree

    /// A layout whose leaves are stroke sets, before lines are numbered.
    private indirect enum Tree {
        case leaf([Int])
        case stack([Tree])
        case columns([Tree])

        var strokes: [Int] {
            switch self {
            case .leaf(let strokes): strokes
            case .stack(let children), .columns(let children): children.flatMap(\.strokes)
            }
        }
    }

    private static func layout(_ strokes: [Int], _ bounds: [CGRect], _ page: PageGeometry) -> Tree {
        let rows = LineSegmenter.segment(strokes.map { bounds[$0] }, page: page)
            .map { row in row.map { strokes[$0] } }
        var nodes: [Tree] = []
        for row in rows {
            let cells = gutterCells(row, bounds, page)
            if cells.count <= 1 {
                nodes.append(.leaf(row))
            } else {
                nodes.append(.columns(cells.map { layout($0, bounds, page) }))
            }
        }
        nodes = mergingAlignedColumns(nodes, bounds, page)
        return nodes.count == 1 ? nodes[0] : .stack(nodes)
    }

    /// Splits a row at gutters wider than `columnGap`. Each cell keeps drawing order.
    private static func gutterCells(_ row: [Int], _ bounds: [CGRect], _ page: PageGeometry) -> [[Int]] {
        guard row.count > 1 else { return [row] }
        let rowBounds = union(row, bounds)
        let gap = columnGap(rowHeight: rowBounds.height, page: page)
        var cells: [[Int]] = []
        var right = -CGFloat.infinity
        for index in row.sorted(by: { bounds[$0].minX < bounds[$1].minX }) {
            if cells.isEmpty || bounds[index].minX - right > gap {
                cells.append([index])
            } else {
                cells[cells.count - 1].append(index)
            }
            right = max(right, bounds[index].maxX)
        }
        return cells.map { $0.sorted() }
    }

    /// Joins consecutive side-by-side rows whose cells line up into columns.
    private static func mergingAlignedColumns(_ nodes: [Tree], _ bounds: [CGRect], _ page: PageGeometry) -> [Tree] {
        var result: [Tree] = []
        for node in nodes {
            if case .columns(let current) = node, case .columns(let previous)? = result.last,
               current.count == previous.count,
               union(node.strokes, bounds).minY - union(result.last!.strokes, bounds).maxY <= page.lineSpacing * 1.5,
               zip(previous, current).allSatisfy({ overlapsHorizontally(union($0.strokes, bounds), union($1.strokes, bounds)) }) {
                result[result.count - 1] = .columns(zip(previous, current).map { stacked($0, $1) })
            } else {
                result.append(node)
            }
        }
        return result
    }

    private static func stacked(_ top: Tree, _ bottom: Tree) -> Tree {
        var children: [Tree] = []
        for node in [top, bottom] {
            if case .stack(let nested) = node { children += nested } else { children.append(node) }
        }
        return .stack(children)
    }

    /// Numbers the leaves in reading order.
    private static func number(_ tree: Tree, _ lines: inout [[Int]]) -> LayoutNode {
        switch tree {
        case .leaf(let strokes):
            lines.append(strokes)
            return .line(lines.count - 1)
        case .stack(let children):
            return .stack(children.map { number($0, &lines) })
        case .columns(let children):
            return .columns(children.map { number($0, &lines) })
        }
    }

    private static func union(_ strokes: [Int], _ bounds: [CGRect]) -> CGRect {
        strokes.dropFirst().reduce(bounds[strokes[0]]) { $0.union(bounds[$1]) }
    }

    private static func overlapsHorizontally(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX < b.maxX && b.minX < a.maxX
    }
}
