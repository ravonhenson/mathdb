import Foundation
import Observation
import PencilKit

/// The state behind the Notes page: the handwriting, the lines found in it, and each
/// line's recognized LaTeX.
///
/// Lines are recognized one at a time, shortly after you stop writing. Results are
/// cached by each line's ink, so editing one line only re-reads that line. The drawing
/// is saved automatically so nothing is lost when the app is closed.
@Observable
final class NoteSession {
    let page: PageGeometry

    var drawing: PKDrawing {
        didSet { drawingDidChange() }
    }
    /// Lines on the page, top to bottom.
    private(set) var lines: [NoteLine] = []
    /// Set when the recognizer itself can't run (as opposed to one line failing).
    private(set) var recognizerError: String?
    private(set) var isRecognizing = false
    /// Changes on every clear so the view swaps in a fresh, blank canvas (see `CanvasView`).
    private(set) var canvasID = 0

    var document: NoteDocument {
        NoteDocument(lines: lines, page: page)
    }

    var isEmpty: Bool {
        drawing.strokes.isEmpty
    }

    /// How long to wait after the last stroke before recognizing.
    private static let pause = Duration.milliseconds(600)

    @ObservationIgnored private var recognizer: MathRecognizer?
    /// Each line's ink, parallel to `lines`.
    @ObservationIgnored private var lineInk: [LineInk] = []
    /// Recognition results by ink, so unchanged lines aren't read again.
    @ObservationIgnored private var results: [LineInk: NoteLine.Status] = [:]
    @ObservationIgnored private var recognition: Task<Void, Never>?
    @ObservationIgnored private var recognitionID = UUID()
    @ObservationIgnored private let store: DrawingStore
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    init(page: PageGeometry = .letter, store: DrawingStore = DrawingStore()) {
        self.page = page
        self.store = store
        drawing = store.load() ?? PKDrawing()
        segment()
    }

    /// Loads the Core ML model and reads any lines not yet recognized. Safe to call more than once.
    func start() async {
        if recognizer == nil {
            do {
                recognizer = try await MathRecognizer.shared()
                recognizerError = nil
            } catch {
                recognizerError = error.localizedDescription
                return
            }
        }
        scheduleRecognition(after: .zero)
    }

    func clear() {
        drawing = PKDrawing()
        canvasID += 1
    }

    /// Forgets every cached result and reads all lines again, e.g. after swapping in a new model.
    func rereadAllLines() {
        results.removeAll()
        for index in lines.indices {
            lines[index].status = .pending
        }
        scheduleRecognition(after: .zero)
    }

    /// Writes the drawing to disk right away, e.g. when the app moves to the background.
    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try store.save(drawing)
        } catch {
            // Saving is best effort; the in-memory state is unaffected.
            print("NoteSession: couldn't save: \(error)")
        }
    }

    // MARK: - Lines

    private func drawingDidChange() {
        segment()
        scheduleRecognition(after: Self.pause)
        scheduleSave()
    }

    /// Splits the drawing into lines, reusing cached results for lines whose ink hasn't changed.
    private func segment() {
        let strokes = drawing.strokes
        let segmentation = LineSegmenter.segment(strokes.map(\.renderBounds), page: page)

        var newLines: [NoteLine] = []
        var newInk: [LineInk] = []
        for (position, indices) in segmentation.enumerated() {
            let ink = LineInk(indices.map { InkFeatures.points(of: strokes[$0]) })
            let bounds = indices.dropFirst().reduce(strokes[indices[0]].renderBounds) {
                $0.union(strokes[$1].renderBounds)
            }
            newLines.append(NoteLine(id: position, bounds: bounds, strokeIndices: indices,
                                     status: results[ink] ?? .pending))
            newInk.append(ink)
        }
        lines = newLines
        lineInk = newInk

        // Keep the cache from growing without bound; undo may still reuse recent entries.
        if results.count > 4 * lines.count + 64 {
            let current = Set(newInk)
            results = results.filter { current.contains($0.key) }
        }
    }

    // MARK: - Recognition

    private func scheduleRecognition(after delay: Duration) {
        recognition?.cancel()
        guard let recognizer else { return }
        recognition = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.recognizePendingLines(with: recognizer)
        }
    }

    private func recognizePendingLines(with recognizer: MathRecognizer) async {
        let id = UUID()
        recognitionID = id
        isRecognizing = true
        defer {
            // A newer pass may have started while this one was cancelled.
            if recognitionID == id { isRecognizing = false }
        }

        while !Task.isCancelled, let index = lines.firstIndex(where: { $0.status == .pending }) {
            let ink = lineInk[index]
            let status: NoteLine.Status
            do {
                let latex = try await recognizer.recognize(ink.strokes)
                status = latex.isEmpty ? .failed("Couldn't read this line.") : .recognized(latex)
            } catch {
                status = .failed(error.localizedDescription)
            }
            // The result is valid for this ink even if the page changed meanwhile.
            results[ink] = status
            for i in lines.indices where lineInk[i] == ink {
                lines[i].status = status
            }
        }
    }

    // MARK: - Saving

    /// Saves shortly after the last change, so writing doesn't hit the disk on every stroke.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
}

/// A line's ink as the recognizer sees it; used as the cache key for its result.
///
/// Points are stored relative to the ink's top-left corner. The recognizer's features
/// don't depend on position either, so a line that is moved keeps its cached result.
nonisolated struct LineInk: Hashable {
    let strokes: [[SIMD2<Float>]]

    init(_ strokes: [[SIMD2<Float>]]) {
        let points = strokes.joined()
        guard let first = points.first else {
            self.strokes = strokes
            return
        }
        let origin = points.reduce(first) { pointwiseMin($0, $1) }
        self.strokes = strokes.map { stroke in stroke.map { $0 - origin } }
    }
}
