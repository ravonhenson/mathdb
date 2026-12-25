import CoreGraphics
import Testing
@testable import MathDBCore

@Suite("Layout")
struct LayoutTests {
    let page = PageGeometry.letter

    @Test func linesStackTopToBottom() {
        let result = LayoutAnalyzer.analyze([rect(80, 48, 60, 22), rect(80, 88, 80, 22), rect(80, 128, 40, 22)], page: page)
        #expect(result.lines == [[0], [1], [2]])
        #expect(result.root == .stack([.line(0), .line(1), .line(2)]))
    }

    @Test func emptyPageHasNoLayout() {
        #expect(LayoutAnalyzer.analyze([], page: page) == .init(lines: [], root: nil))
    }

    @Test func wideGutterMakesColumns() {
        let result = LayoutAnalyzer.analyze([rect(80, 48, 30, 22), rect(115, 50, 40, 20),
                                             rect(330, 48, 30, 22), rect(365, 50, 40, 20)], page: page)
        #expect(result.lines == [[0, 1], [2, 3]])
        #expect(result.root == .columns([.line(0), .line(1)]))
    }

    @Test func alignedRowsMergeIntoColumnsReadColumnByColumn() {
        let result = LayoutAnalyzer.analyze([rect(80, 48, 80, 22), rect(330, 48, 80, 22),
                                             rect(80, 88, 150, 22), rect(330, 88, 160, 22),
                                             rect(80, 168, 400, 22)], page: page)
        #expect(result.lines == [[0], [2], [1], [3], [4]])
        #expect(result.root == .stack([.columns([.stack([.line(0), .line(1)]), .stack([.line(2), .line(3)])]), .line(4)]))
    }

    @Test func offsetBaselinesStillSplitIntoColumns() {
        let result = LayoutAnalyzer.analyze([rect(80, 48, 80, 22), rect(330, 60, 80, 22),
                                             rect(80, 88, 150, 22), rect(330, 100, 160, 22)], page: page)
        #expect(result.root == .columns([.stack([.line(0), .line(1)]), .stack([.line(2), .line(3)])]))
    }

    @Test func wordGapsDontSplitColumns() {
        let result = LayoutAnalyzer.analyze([rect(80, 48, 40, 22), rect(132, 48, 30, 22),
                                             rect(175, 48, 50, 22), rect(240, 48, 25, 22)], page: page)
        #expect(result.lines == [[0, 1, 2, 3]])
        #expect(result.root == .line(0))
    }

    @Test func fractionBarJoinsNumeratorAndDenominator() {
        // Numerator and denominator are far apart vertically but bridged by the bar.
        let lines = LineSegmenter.segment([rect(100, 40, 20, 20), rect(90, 66, 40, 2), rect(100, 74, 20, 20)], page: page)
        #expect(lines == [[0, 1, 2]])
    }

    @Test func strokesKeepDrawingOrderWithinALine() {
        let lines = LineSegmenter.segment([rect(200, 48, 20, 20), rect(100, 48, 20, 20)], page: page)
        #expect(lines == [[0, 1]])
    }
}

@Suite("Inline chunks")
struct ChunkerTests {
    @Test func splitsAtWordGaps() {
        let chunks = InlineChunker.chunks([rect(80, 48, 40, 22), rect(132, 48, 10, 22), rect(146, 52, 10, 14),
                                           rect(160, 48, 10, 22), rect(182, 48, 30, 22)],
                                          modes: Array(repeating: .auto, count: 5), lineHeight: 26)
        #expect(chunks.map(\.strokes) == [[0], [1, 2, 3], [4]])
    }

    @Test func explicitModeChangeSplitsWithoutAGap() {
        let chunks = InlineChunker.chunks([rect(80, 48, 40, 22), rect(122, 48, 10, 22), rect(134, 48, 30, 22)],
                                          modes: [.text, .math, .text], lineHeight: 26)
        #expect(chunks.map(\.strokes) == [[0], [1], [2]])
        #expect(chunks.map(\.mode) == [.text, .math, .text])
    }

    @Test func autoStrokeJoinsAnExplicitChunk() {
        let chunks = InlineChunker.chunks([rect(80, 48, 30, 22), rect(85, 60, 20, 3)], modes: [.auto, .math], lineHeight: 26)
        #expect(chunks.map(\.strokes) == [[0, 1]])
        #expect(chunks[0].mode == .math)
    }
}
