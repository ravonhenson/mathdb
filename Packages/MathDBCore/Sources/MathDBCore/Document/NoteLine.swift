import CoreGraphics
import Foundation

/// A stretch of one line read as one kind, placed on the page.
public struct NoteRun: Equatable, Sendable {
    public var kind: InkKind
    /// Plain text, or LaTeX.
    public var content: String
    /// The run's ink bounds, in page coordinates.
    public var bounds: CGRect
    /// Indices into the drawing's strokes.
    public var strokeIndices: [Int]

    public init(kind: InkKind, content: String, bounds: CGRect, strokeIndices: [Int]) {
        self.kind = kind
        self.content = content
        self.bounds = bounds
        self.strokeIndices = strokeIndices
    }
}

/// What a read line contains.
public enum LineComposition: Equatable, Sendable {
    case math
    case text
    /// Prose with inline math.
    case mixed
}

/// One line of handwriting on a note page and what the recognizers made of it.
public struct NoteLine: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case pending
        /// Left to right. A single math run is a display equation; otherwise the line is
        /// prose, with any math runs inline.
        case recognized([NoteRun])
        case failed(RecognitionError)

        /// Places a line's reading on the page: line-relative stroke indices become
        /// drawing indices, and each run gets its ink's current bounds.
        ///
        /// - Parameters:
        ///   - strokeIndices: The line's strokes, as drawing indices, in the order the
        ///     reading's indices refer to.
        ///   - bounds: A drawing stroke's bounds.
        public init(_ reading: LineReading, strokeIndices: [Int], bounds: (Int) -> CGRect) {
            switch reading {
            case .failed(let error):
                self = .failed(error)
            case .runs(let runs):
                self = .recognized(runs.compactMap { run in
                    let global = run.strokes.filter(strokeIndices.indices.contains).map { strokeIndices[$0] }
                    guard let first = global.first else { return nil }
                    let union = global.dropFirst().reduce(bounds(first)) { $0.union(bounds($1)) }
                    return NoteRun(kind: run.kind, content: run.content, bounds: union, strokeIndices: global)
                })
            }
        }
    }

    /// Position in reading order, counting from 0.
    public let id: Int
    /// The line's ink bounds, in page coordinates.
    public let bounds: CGRect
    /// Indices into the drawing's strokes, in drawing order.
    public let strokeIndices: [Int]
    /// How the line's strokes were marked, by majority: text, math, or auto.
    public let mode: InkMode
    public var status: Status

    public init(id: Int, bounds: CGRect, strokeIndices: [Int], mode: InkMode, status: Status) {
        self.id = id
        self.bounds = bounds
        self.strokeIndices = strokeIndices
        self.mode = mode
        self.status = status
    }

    /// What the line is, once read; before that, its explicit mode, if any.
    public var composition: LineComposition? {
        if case .recognized(let runs) = status, !runs.isEmpty {
            let kinds = Set(runs.map(\.kind))
            if kinds.count > 1 { return .mixed }
            return kinds.first == .math ? .math : .text
        }
        switch mode {
        case .math: return .math
        case .text: return .text
        case .auto: return nil
        }
    }

    /// The line's reading as one string, with inline math in `$…$`.
    public var readingText: String? {
        guard case .recognized(let runs) = status, !runs.isEmpty else { return nil }
        if runs.count == 1 { return runs[0].content }
        return NoteDocument.joinInlines(runs.map { $0.kind == .math ? "$\($0.content)$" : $0.content })
    }

    public var isPending: Bool { status == .pending }
}
