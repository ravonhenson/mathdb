import Foundation

/// Turns a reading the user typed into the line's runs, so a fixed line shows and
/// exports what they wrote.
///
/// The typed text uses the format a line's reading is shown in: LaTeX for a math line,
/// plain text for a text line, and `$…$` around inline math in prose. A line of math can
/// also be typed as `$…$` or `$$…$$`.
public enum LineCorrection {
    public enum Problem: Error, Equatable, Sendable {
        case empty
        /// An odd number of `$`, so it's unclear where math starts or ends.
        case unbalancedDollars

        public var message: String {
            switch self {
            case .empty: "Type what the line says."
            case .unbalancedDollars: "Put each piece of math between two $ signs."
            }
        }
    }

    /// The runs `text` reads as, left to right.
    ///
    /// - Parameters:
    ///   - defaultKind: What text with no `$` is: math for a math line, text otherwise.
    ///   - previous: The line's runs before the fix. When the fix keeps the same kinds of
    ///     run in the same order, each run keeps its strokes.
    ///   - strokeLefts: The left edge of each of the line's strokes, in line order.
    ///     Otherwise the strokes are shared out left to right, in proportion to each
    ///     run's length.
    public static func runs(from text: String, defaultKind: InkKind, previous: [RunReading],
                            strokeLefts: [Double]) -> Result<[RunReading], Problem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }

        let pieces: [(kind: InkKind, content: String)]
        if trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$"), trimmed.count > 4,
           !trimmed.dropFirst(2).dropLast(2).contains("$") {
            pieces = [(.math, String(trimmed.dropFirst(2).dropLast(2)))]
        } else if trimmed.contains("$") {
            let parts = trimmed.split(separator: "$", omittingEmptySubsequences: false)
            guard parts.count % 2 == 1 else { return .failure(.unbalancedDollars) }
            pieces = parts.enumerated().map { index, part in
                (index % 2 == 1 ? InkKind.math : .text, String(part))
            }
        } else {
            pieces = [(defaultKind, trimmed)]
        }
        let kept = pieces
            .map { (kind: $0.kind, content: $0.content.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.content.isEmpty }
        guard !kept.isEmpty else { return .failure(.empty) }

        if previous.map(\.kind) == kept.map(\.kind) {
            return .success(zip(kept, previous).map { RunReading(kind: $0.kind, content: $0.content, strokes: $1.strokes) })
        }
        let shares = share(strokeLefts: strokeLefts, among: kept.map { max($0.content.count, 1) })
        return .success(zip(kept, shares).map { RunReading(kind: $0.kind, content: $0.content, strokes: $1) })
    }

    /// The line's strokes split left to right into one group per run, sized by `weights`.
    /// Every run gets at least one stroke while there are strokes to go around.
    static func share(strokeLefts: [Double], among weights: [Int]) -> [[Int]] {
        let order = strokeLefts.indices.sorted { strokeLefts[$0] < strokeLefts[$1] }
        guard weights.count > 1 else { return [order.sorted()] }
        let total = Double(weights.reduce(0, +))
        var groups: [[Int]] = []
        var next = 0
        var covered = 0.0
        for (index, weight) in weights.enumerated() {
            covered += Double(weight)
            let remainingRuns = weights.count - index - 1
            var end = index == weights.count - 1 ? order.count : Int((covered / total * Double(order.count)).rounded())
            end = max(end, min(next + 1, order.count))          // at least one stroke
            end = min(end, max(order.count - remainingRuns, next)) // leave one for each later run
            groups.append(order[next..<end].sorted())
            next = end
        }
        // With fewer strokes than runs, later runs share the last stroke so none is empty.
        if let last = order.last {
            groups = groups.map { $0.isEmpty ? [last] : $0 }
        }
        return groups
    }

    /// Runs as one string, as a line's reading is shown: a lone math run as its LaTeX,
    /// otherwise prose with inline math in `$…$`.
    public static func text(of runs: [RunReading]) -> String {
        if runs.count == 1 { return runs[0].content }
        return NoteDocument.joinInlines(runs.map { $0.kind == .math ? "$\($0.content)$" : $0.content })
    }

    /// The sample kind of a line read as `runs`.
    public static func kind(of runs: [RunReading]) -> HandwritingSample.Kind {
        let kinds = Set(runs.map(\.kind))
        if kinds.count > 1 { return .mixed }
        return kinds.first == .math ? .math : .text
    }
}
