import CoreGraphics

/// Splits one line into chunks at word-sized gaps, left to right, for finding inline
/// math in prose. A chunk also ends where the explicit pen mode changes (Text strokes
/// next to Math strokes), even without a gap, so switching the pen mid-sentence marks
/// exactly what was written in each mode.
public enum InlineChunker {
    public struct Chunk: Equatable, Sendable {
        /// Indices into the line's strokes, in drawing order.
        public var strokes: [Int]
        /// The chunk's explicit mode, or `.auto` if none of its strokes has one.
        public var mode: InkMode
    }

    /// The gap that separates words; letters within a word sit closer than this.
    public static func wordGap(lineHeight: CGFloat) -> CGFloat {
        max(7, lineHeight * 0.35)
    }

    public static func chunks(_ bounds: [CGRect], modes: [InkMode], lineHeight: CGFloat) -> [Chunk] {
        let gap = wordGap(lineHeight: lineHeight)
        var chunks: [Chunk] = []
        var right = -CGFloat.infinity
        for index in bounds.indices.sorted(by: { bounds[$0].minX < bounds[$1].minX }) {
            let mode = modes[index]
            let conflicts = chunks.last.map { $0.mode != .auto && mode != .auto && $0.mode != mode } ?? false
            if chunks.isEmpty || bounds[index].minX - right > gap || conflicts {
                chunks.append(Chunk(strokes: [index], mode: mode))
                right = bounds[index].maxX
            } else {
                chunks[chunks.count - 1].strokes.append(index)
                if chunks[chunks.count - 1].mode == .auto {
                    chunks[chunks.count - 1].mode = mode
                }
                right = max(right, bounds[index].maxX)
            }
        }
        return chunks.map { Chunk(strokes: $0.strokes.sorted(), mode: $0.mode) }
    }
}
