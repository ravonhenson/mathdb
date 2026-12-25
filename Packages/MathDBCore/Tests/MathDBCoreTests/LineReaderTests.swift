import CoreGraphics
import Testing
@testable import MathDBCore

@Suite("Line reader")
struct LineReaderTests {
    /// "Let  x  be": three word chunks.
    let sentence = [rect(80, 48, 40, 22), rect(140, 52, 12, 14), rect(170, 48, 30, 22)]

    @Test func plans() {
        func chunk(_ mode: InkMode) -> InlineChunker.Chunk { .init(strokes: [0], mode: mode) }
        #expect(LineReader.plan([chunk(.math), chunk(.math)]) == .whole(.math))
        #expect(LineReader.plan([chunk(.text)]) == .whole(.text))
        #expect(LineReader.plan([chunk(.auto), chunk(.auto)]) == .decideWhole)
        #expect(LineReader.plan([chunk(.text), chunk(.math)]) == .inline)
        #expect(LineReader.plan([chunk(.text), chunk(.auto)]) == .inline)
    }

    @Test func explicitMathReadsWholeLineAsMath() async throws {
        let fake = FakeRecognizers(math: [[0, 1, 2]: candidate("x+y=1")])
        let reading = try await LineReader().read(bounds: sentence, modes: [.math, .math, .math], with: fake)
        #expect(reading == .runs([RunReading(kind: .math, content: "x+y=1", strokes: [0, 1, 2])]))
        #expect(await fake.calls == ["math [0, 1, 2]"])
    }

    @Test func autoEquationStaysDisplayed() async throws {
        let fake = FakeRecognizers(math: [[0, 1, 2]: candidate("x^{2}+y=1", 0.95)],
                                   text: [[0, 1, 2]: candidate("x2+y=1", 0.6)])
        let reading = try await LineReader().read(bounds: sentence, modes: [.auto, .auto, .auto], with: fake)
        #expect(reading == .runs([RunReading(kind: .math, content: "x^{2}+y=1", strokes: [0, 1, 2])]))
    }

    @Test func autoProseFindsInlineVariable() async throws {
        let fake = FakeRecognizers(
            math: [[0, 1, 2]: candidate("Letxbe", 0.3), [1]: candidate("x")],
            text: [[0, 1, 2]: candidate("Let x be"), [0]: candidate("Let"), [1]: candidate("x"),
                   [2]: candidate("be")],
            words: ["let", "be"])
        let reading = try await LineReader().read(bounds: sentence, modes: [.auto, .auto, .auto], with: fake)
        #expect(reading == .runs([RunReading(kind: .text, content: "Let", strokes: [0]),
                                  RunReading(kind: .math, content: "x", strokes: [1]),
                                  RunReading(kind: .text, content: "be", strokes: [2])]))
    }

    @Test func autoProseWithoutMathUsesTheWholeLineReading() async throws {
        let fake = FakeRecognizers(
            math: [[0, 1, 2]: candidate("Letusbe", 0.3)],
            text: [[0, 1, 2]: candidate("Let us be"), [0]: candidate("Let"), [1]: candidate("us"), [2]: candidate("be")],
            words: ["let", "us", "be"])
        let reading = try await LineReader().read(bounds: sentence, modes: [.auto, .auto, .auto], with: fake)
        #expect(reading == .runs([RunReading(kind: .text, content: "Let us be", strokes: [0, 1, 2])]))
    }

    @Test func inlineDetectionCanBeTurnedOff() async throws {
        let fake = FakeRecognizers(math: [[0, 1, 2]: candidate("Letxbe", 0.3)],
                                   text: [[0, 1, 2]: candidate("Let x be")])
        let reading = try await LineReader(detectsInlineMath: false)
            .read(bounds: sentence, modes: [.auto, .auto, .auto], with: fake)
        #expect(reading == .runs([RunReading(kind: .text, content: "Let x be", strokes: [0, 1, 2])]))
        #expect(await fake.calls.count == 2)  // no per-chunk reads
    }

    @Test func penSwitchMakesInlineMath() async throws {
        let fake = FakeRecognizers(math: [[1]: candidate("n=1")],
                                   text: [[0]: candidate("when"), [2]: candidate(", both")])
        let bounds = [rect(80, 48, 40, 22), rect(122, 48, 30, 22), rect(154, 48, 40, 22)]
        let reading = try await LineReader().read(bounds: bounds, modes: [.text, .math, .text], with: fake)
        #expect(reading == .runs([RunReading(kind: .text, content: "when", strokes: [0]),
                                  RunReading(kind: .math, content: "n=1", strokes: [1]),
                                  RunReading(kind: .text, content: ", both", strokes: [2])]))
    }

    @Test func failureIsAReading() async throws {
        let fake = FakeRecognizers(mathError: .tooLong(points: 3000, limit: 2048))
        let reading = try await LineReader().read(bounds: sentence, modes: [.math, .math, .math], with: fake)
        #expect(reading == .failed(.tooLong(points: 3000, limit: 2048)))
    }

    @Test func cancellationIsThrownNotReturned() async {
        let fake = FakeRecognizers(mathError: .cancelled)
        await #expect(throws: CancellationError.self) {
            _ = try await LineReader().read(bounds: sentence, modes: [.math, .math, .math], with: fake)
        }
    }

    @Test func cancelledTaskThrows() async {
        let fake = FakeRecognizers(math: [[0, 1, 2]: candidate("x")])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await LineReader().read(bounds: sentence, modes: [.math, .math, .math], with: fake)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func emptyLineFails() async throws {
        let reading = try await LineReader().read(bounds: [], modes: [], with: FakeRecognizers())
        #expect(reading == .failed(.nothingRecognized(.text)))
    }
}

@Suite("Classifier")
struct ClassifierTests {
    let words: Set<String> = ["the", "is", "then", "choose", "and"]

    @Test(arguments: [("x", InkKind.math), ("a", .text), ("Then,", .text), ("f(x)", .math), ("sin", .math),
                      ("is", .text), ("x2", .math), (",", .text), ("qzt", .math)])
    func chunkKinds(text: String, expected: InkKind) async {
        let kind = await LineClassifier.chunkKind(candidate(text, 0.8)) { words.contains($0.lowercased()) }
        #expect(kind == expected)
    }

    @Test func unreadableChunkIsMath() async {
        #expect(await LineClassifier.chunkKind(nil) { _ in true } == .math)
        #expect(await LineClassifier.chunkKind(candidate("word", 0.1)) { _ in true } == .math)
    }

    @Test func wholeLineDecision() {
        #expect(LineClassifier.kind(math: candidate("x^{2}=1", 0.95), text: candidate("x2=1", 0.9)) == .math)
        #expect(LineClassifier.kind(math: candidate("Proofbyinduction", 0.4), text: candidate("Proof by induction")) == .text)
        #expect(LineClassifier.kind(math: candidate("x"), text: nil) == .math)
    }
}
