import CoreGraphics

/// Reads one line as runs of prose and math, using the recognizers it's given.
///
/// The line is split into word-sized chunks (`InlineChunker`), then planned:
/// - **All Math** or **all Text** (explicit pen modes): read whole as that kind.
/// - **All Auto:** read whole by both recognizers; `LineClassifier` decides between a
///   display equation and prose. Prose then gets inline-math detection.
/// - **Mixed:** explicit chunks keep their kind; Auto chunks are classified one by one
///   (`LineClassifier.chunkKind`).
///
/// Neighboring chunks of one kind are then read together, so a Math-pen phrase inside a
/// Text sentence, or a variable in an Auto sentence, becomes one inline math run.
///
/// Cancellation is never a result: if the task is cancelled, `read` throws instead of
/// returning a reading that would be cached.
public struct LineReader: Sendable {
    /// Classify Auto chunks one by one to find inline math. When off, Auto lines are
    /// read whole as math or text, which is faster and avoids guessing.
    public var detectsInlineMath: Bool

    public init(detectsInlineMath: Bool = true) {
        self.detectsInlineMath = detectsInlineMath
    }

    public enum Plan: Equatable, Sendable {
        /// Every chunk was marked this kind.
        case whole(InkKind)
        /// No chunk was marked: decide between a display equation and prose.
        case decideWhole
        /// Some chunks were marked, some weren't (or were marked differently).
        case inline
    }

    public static func plan(_ chunks: [InlineChunker.Chunk]) -> Plan {
        let modes = Set(chunks.map(\.mode))
        if modes == [.math] { return .whole(.math) }
        if modes == [.text] { return .whole(.text) }
        if modes == [.auto] { return .decideWhole }
        return .inline
    }

    /// - Parameters:
    ///   - bounds: Each of the line's strokes' bounds, in drawing order.
    ///   - modes: Each stroke's mode, parallel to `bounds`.
    public func read(bounds: [CGRect], modes: [InkMode],
                     with recognizers: some LineRecognizing) async throws(CancellationError) -> LineReading {
        guard let first = bounds.first else { return .failed(.nothingRecognized(.text)) }
        let all = Array(bounds.indices)
        let lineHeight = bounds.dropFirst().reduce(first) { $0.union($1) }.height
        let chunks = InlineChunker.chunks(bounds, modes: modes, lineHeight: lineHeight)

        var wholeText: Result<Candidate, RecognitionError>?
        switch Self.plan(chunks) {
        case .whole(.math):
            return LineReading(try await attempt { () async throws(RecognitionError) in try await recognizers.readMath(all) },
                               kind: .math, strokes: all)
        case .whole(.text):
            return LineReading(try await attempt { () async throws(RecognitionError) in
                try await recognizers.readText(all, languageCorrection: true)
            }, kind: .text, strokes: all)
        case .decideWhole:
            let math = try await attempt { () async throws(RecognitionError) in try await recognizers.readMath(all) }
            let text = try await attempt { () async throws(RecognitionError) in
                try await recognizers.readText(all, languageCorrection: true)
            }
            if LineClassifier.kind(math: try? math.get(), text: try? text.get()) == .math {
                return LineReading(math, kind: .math, strokes: all)
            }
            guard detectsInlineMath else { return LineReading(text, kind: .text, strokes: all) }
            wholeText = text
        case .inline:
            break
        }

        // Prose, perhaps with inline math: explicit chunks keep their kind; classify the rest.
        var kinds = chunks.map(\.mode.requestedKind)
        for (index, chunk) in chunks.enumerated() where kinds[index] == nil {
            guard detectsInlineMath else {
                kinds[index] = .text
                continue
            }
            let candidate = try await attempt { () async throws(RecognitionError) in
                try await recognizers.readText(chunk.strokes, languageCorrection: false)
            }
            kinds[index] = await LineClassifier.chunkKind(try? candidate.get(), isWord: recognizers.isWord)
        }

        let groups = Self.group(chunks, kinds: kinds.map { $0 ?? .text })
        if groups.count == 1, groups[0].kind == .text, let wholeText {
            return LineReading(wholeText, kind: .text, strokes: all)
        }

        var runs: [RunReading] = []
        var firstError: RecognitionError?
        for group in groups {
            let result = try await attempt { () async throws(RecognitionError) in
                group.kind == .math
                    ? try await recognizers.readMath(group.strokes)
                    : try await recognizers.readText(group.strokes, languageCorrection: true)
            }
            switch result {
            case .success(let candidate):
                runs.append(RunReading(kind: group.kind, content: candidate.content, strokes: group.strokes))
            case .failure(let error):
                firstError = firstError ?? error
            }
        }
        return runs.isEmpty ? .failed(firstError ?? .nothingRecognized(.text)) : .runs(runs)
    }

    /// Joins neighboring chunks of one kind. Each group's strokes are in drawing order.
    static func group(_ chunks: [InlineChunker.Chunk], kinds: [InkKind]) -> [(kind: InkKind, strokes: [Int])] {
        var groups: [(kind: InkKind, strokes: [Int])] = []
        for (chunk, kind) in zip(chunks, kinds) {
            if groups.last?.kind == kind {
                groups[groups.count - 1].strokes += chunk.strokes
            } else {
                groups.append((kind, chunk.strokes))
            }
        }
        return groups.map { ($0.kind, $0.strokes.sorted()) }
    }

    /// Runs one recognizer call, turning its failure into a value but cancellation
    /// (of the call or of this task) into a thrown error, so it's never cached.
    private func attempt(
        _ body: () async throws(RecognitionError) -> Candidate
    ) async throws(CancellationError) -> Result<Candidate, RecognitionError> {
        let result: Result<Candidate, RecognitionError>
        do throws(RecognitionError) {
            result = .success(try await body())
        } catch {
            result = .failure(error)
        }
        if Task.isCancelled || result == .failure(.cancelled) {
            throw CancellationError()
        }
        return result
    }
}
