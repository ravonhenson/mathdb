import OSLog
import Foundation
import MathDBCore
import Observation
import PencilKit
import SwiftData

/// The state behind one open note: its ink, layout, line readings, and LaTeX document.
///
/// Coordinates, but doesn't implement, the steps of the pipeline:
///
///     drawing ─▶ InkIndex.snapshot ─▶ LayoutAnalyzer ─▶ lines (+ LineKey per line)
///                                                         │ pending lines, visible first
///                                                         ▼
///             NoteDocument ◀── readings ◀── RecognitionPipeline (LineReader, off main)
///
/// Data flows one way. Ink is the source of truth; lines, readings, the document, and
/// the note's summary are derived from it. Readings are cached by `LineKey` in memory
/// and in `ReadingStore`, so unchanged lines are never read twice, even across launches.
@Observable
final class NoteEditorModel {
    let note: Note
    let page: PageGeometry

    var drawing: PKDrawing {
        didSet { drawingDidChange() }
    }
    /// The mode given to new strokes; remembered per note.
    var penMode: InkMode {
        didSet { note.penMode = penMode }
    }
    /// Lines on the page, in reading order.
    private(set) var lines: [NoteLine] = []
    /// How the lines are arranged; `nil` on an empty page.
    private(set) var layout: LayoutNode?
    /// The LaTeX layer, rebuilt only when lines, layout, or title change.
    private(set) var document: NoteDocument
    /// Set when the math recognizer itself can't run (as opposed to one line failing).
    private(set) var recognizerError: String?
    private(set) var isRecognizing = false
    /// Changes on every clear so the view swaps in a fresh, blank canvas.
    private(set) var canvasID = 0

    /// Bumped whenever a reading arrives, including readings of `readingRegions`, so
    /// views showing `lines(of:)` update.
    private(set) var readingsVersion = 0
    /// Groups of strokes read as pages of their own, besides the page's lines (card
    /// mode's boxes, which may cover part of a line or several). Read with the page.
    @ObservationIgnored var readingRegions: [Set<StrokeID>] = [] {
        didSet { if readingRegions != oldValue { schedule(after: .zero) } }
    }

    /// The part of the page on screen, in page coordinates. Lines here are read first.
    @ObservationIgnored var visibleRect: CGRect = .null

    var isEmpty: Bool { snapshot.isEmpty }

    /// How long to wait after the last stroke before reading.
    private static let pause = Duration.milliseconds(600)
    /// How long to wait after the last change before saving.
    private static let saveDelay = Duration.milliseconds(1500)
    /// Bump when `LineReader`'s logic changes, so old readings aren't reused.
    private static let readerVersion = "reader-2"

    @ObservationIgnored private let makeRecognizer: () async throws -> MathRecognizer
    @ObservationIgnored private let inkIndex = InkIndex()
    @ObservationIgnored private let pipeline = RecognitionPipeline()
    @ObservationIgnored private var recognizer: MathRecognizer?
    /// Everything a reading depends on besides the ink; `nil` until the model loads.
    @ObservationIgnored private var recognizerVersion: String?
    @ObservationIgnored private var snapshot = InkSnapshot.empty
    @ObservationIgnored private var strokeModes: [StrokeID: InkMode]
    /// Each line's cache key, parallel to `lines`; `nil` until the recognizer is known.
    @ObservationIgnored private var lineKeys: [LineKey?] = []
    @ObservationIgnored private var readings: [LineKey: LineReading] = [:]
    /// Readings the user typed in. They win over the recognizer's and are kept when
    /// lines are read again.
    @ObservationIgnored private var corrections: [LineKey: LineReading] = [:]
    @ObservationIgnored private var scheduling: Task<Void, Never>?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var inkChanged = false
    @ObservationIgnored private var readingsChanged = false

    /// - Parameter makeRecognizer: Loads the math recognizer; injectable for tests.
    init(note: Note, page: PageGeometry = .letter,
         makeRecognizer: @escaping () async throws -> MathRecognizer = { try await MathRecognizer.shared() }) {
        self.note = note
        self.page = page
        self.makeRecognizer = makeRecognizer
        penMode = note.penMode
        let drawing = note.drawing
        var modes = note.strokeModes
        // Strokes saved without a mode are left for the app to decide.
        for stroke in drawing.strokes where modes[StrokeID(stroke)] == nil {
            modes[StrokeID(stroke)] = .auto
        }
        strokeModes = modes
        self.drawing = drawing
        document = NoteDocument(title: note.title, lines: [], page: page)

        pipeline.onReading = { [weak self] key, reading in self?.apply(reading, for: key) }
        pipeline.onBusyChange = { [weak self] busy in self?.isRecognizing = busy }
        segment()
    }

    /// Loads the recognizer and saved readings, then reads what's left. Safe to call again.
    func start() async {
        if recognizer == nil {
            let id = note.id
            async let stored = ReadingStore.load(note: id)
            async let corrected = ReadingStore.loadCorrections(note: id)
            do {
                let recognizer = try await makeRecognizer()
                self.recognizer = recognizer
                recognizerVersion = [recognizer.version, Self.readerVersion,
                                     "vision-\(ProcessInfo.processInfo.operatingSystemVersionString)"]
                    .joined(separator: "|")
                recognizerError = nil
            } catch {
                recognizerError = error.localizedDescription
                Log.recognition.error("Recognizer unavailable: \(error)")
                return
            }
            readings.merge(await stored) { current, _ in current }
            corrections.merge(await corrected) { current, _ in current }
            segment()
        }
        schedule(after: .zero)
    }

    /// Saves and stops background work. Call when the note closes.
    func close() {
        saveNow()
        scheduling?.cancel()
        pipeline.cancelAll()
    }

    func clear() {
        drawing = PKDrawing()
        canvasID += 1
    }

    func rename(to title: String) {
        note.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        note.updatedAt = .now
        rebuildDocument()
        saveNow()
    }

    /// Switches what was tapped between Text and Math: one run of a line that mixes
    /// prose and math, or else the whole line. Undoable.
    func toggleKind(of line: NoteLine, at point: CGPoint, undoManager: UndoManager?) {
        var strokes = line.strokeIndices
        var target: InkMode = line.composition == .math ? .text : .math
        if case .recognized(let runs) = line.status, runs.count > 1,
           let run = runs.first(where: { $0.bounds.insetBy(dx: -4, dy: -12).contains(point) }) {
            strokes = run.strokeIndices
            target = InkMode(run.kind.toggled)
        }
        let ids = strokes.filter(snapshot.ids.indices.contains).map { snapshot.ids[$0] }
        setModes(Dictionary(ids.map { ($0, target) }, uniquingKeysWith: { first, _ in first }),
                 actionName: target == .math ? "Read as Math" : "Read as Text", undoManager: undoManager)
    }

    /// The cache key of the line at `index` in `lines`; `nil` until the recognizer loads.
    func key(ofLine index: Int) -> LineKey? {
        lineKeys.indices.contains(index) ? lineKeys[index] : nil
    }

    // MARK: - Fixing readings

    /// What identifies the recognizers in a sample.
    var readerVersion: String { recognizerVersion ?? "unknown" }

    /// Whether the user typed in the reading of the line at `index`.
    func isCorrected(lineAt index: Int) -> Bool {
        _ = readingsVersion
        return key(ofLine: index).map { corrections[$0] != nil } ?? false
    }

    /// Replaces the reading of the line at `index` with what the user typed, and keeps
    /// it as a handwriting sample if they've agreed to that. Typing the same reading
    /// confirms it instead.
    ///
    /// - Returns: Why the text can't be used, or `nil` once the line is fixed.
    @discardableResult
    func correct(lineAt index: Int, to text: String) -> LineCorrection.Problem? {
        guard lines.indices.contains(index), let key = key(ofLine: index) else { return .empty }
        let line = lines[index]
        var previous: [RunReading] = []
        if case .runs(let runs)? = corrections[key] ?? readings[key] { previous = runs }
        let defaultKind: InkKind = switch line.composition {
        case .math: .math
        case .text, .mixed: .text
        case nil: line.mode == .text ? .text : .math
        }
        let lefts = line.strokeIndices.map { Double(snapshot.bounds[$0].minX) }
        let runs: [RunReading]
        switch LineCorrection.runs(from: text, defaultKind: defaultKind, previous: previous, strokeLefts: lefts) {
        case .failure(let problem): return problem
        case .success(let fixed): runs = fixed
        }
        let recognized = previous.isEmpty ? nil : LineCorrection.text(of: previous)
        let label = LineCorrection.text(of: runs)
        if label == recognized, runs.map(\.kind) == previous.map(\.kind) {
            confirm(lineAt: index)
            return nil
        }
        let reading = LineReading.runs(runs)
        corrections[key] = reading
        apply(reading, for: key)
        saveCorrections()
        HandwritingSamples.record(sample(of: line, label: label, kind: LineCorrection.kind(of: runs),
                                         source: .correction, recognized: recognized))
        return nil
    }

    /// The user says the line at `index` reads right: keeps it as a handwriting sample if
    /// they've agreed to that.
    ///
    /// - Returns: Whether a sample was saved.
    @discardableResult
    func confirm(lineAt index: Int) -> Bool {
        guard lines.indices.contains(index), case .recognized(let runs) = lines[index].status, !runs.isEmpty,
              let text = lines[index].readingText else { return false }
        let kinds = Set(runs.map(\.kind))
        let kind: HandwritingSample.Kind = kinds.count > 1 ? .mixed : (kinds.first == .math ? .math : .text)
        return HandwritingSamples.record(sample(of: lines[index], label: text, kind: kind,
                                                source: .confirmation, recognized: text))
    }

    private func sample(of line: NoteLine, label: String, kind: HandwritingSample.Kind,
                        source: HandwritingSample.Source, recognized: String?) -> HandwritingSample {
        let strokes = drawing.strokes
        let picked = line.strokeIndices.filter(strokes.indices.contains).map { strokes[$0] }
        return HandwritingSamples.sample(of: picked, label: label, kind: kind, source: source,
                                         recognized: recognized, recognizerVersion: readerVersion)
    }

    private func saveCorrections() {
        let current = Set(lineKeys.compactMap { $0 })
        // Keep fixes of lines that are gone for now (undo may bring them back), but not forever.
        if corrections.count > 2 * current.count + 32 {
            corrections = corrections.filter { current.contains($0.key) }
        }
        let toSave = corrections
        let id = note.id
        // Unsaved study pages have no note to keep fixes for.
        guard note.modelContext != nil else { return }
        Task { await ReadingStore.saveCorrections(toSave, note: id) }
    }

    /// Forgets every reading and reads all lines again, e.g. after changing the model.
    func rereadAllLines() {
        readings = corrections
        readingsChanged = true
        segment()
        schedule(after: .zero)
    }

    /// Drops unsaved changes and stops all work, e.g. before the note is deleted.
    func discardPendingChanges() {
        pendingSave?.cancel()
        pendingSave = nil
        scheduling?.cancel()
        pipeline.cancelAll()
        inkChanged = false
        readingsChanged = false
    }

    // MARK: - Ink and lines

    private func drawingDidChange() {
        // New strokes take the current pen mode.
        for stroke in drawing.strokes where strokeModes[StrokeID(stroke)] == nil {
            strokeModes[StrokeID(stroke)] = penMode
        }
        segment()
        schedule(after: Self.pause)
        markInkChanged()
    }

    /// Sets strokes' modes and registers the inverse with `undoManager`.
    private func setModes(_ modes: [StrokeID: InkMode], actionName: String, undoManager: UndoManager?) {
        let previous = Dictionary(modes.keys.map { ($0, strokeModes[$0] ?? .auto) },
                                  uniquingKeysWith: { first, _ in first })
        strokeModes.merge(modes) { _, new in new }
        undoManager?.registerUndo(withTarget: self) { model in
            model.setModes(previous, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
        segment()
        schedule(after: .zero)
        markInkChanged()
    }

    /// The strokes `ids` laid out and read as a page of their own: the lines of just
    /// that ink, in reading order. Stroke indices are into the whole drawing. A group
    /// that is exactly one of the page's lines gets that line's key, so its reading is
    /// shared. Lines not read yet are pending; put the group in `readingRegions` to
    /// have them read.
    func lines(of ids: Set<StrokeID>) -> [NoteLine] {
        _ = readingsVersion
        _ = lines
        return regionLines(ids).map(\.line)
    }

    private func regionLines(_ ids: Set<StrokeID>) -> [(line: NoteLine, key: LineKey?)] {
        let snapshot = snapshot
        let indices = snapshot.ids.indices.filter { ids.contains(snapshot.ids[$0]) }
        guard !indices.isEmpty else { return [] }
        let analysis = LayoutAnalyzer.analyze(indices.map { snapshot.bounds[$0] }, page: page)
        return analysis.lines.enumerated().map { position, local in
            makeLine(position, indices: local.map { indices[$0] })
        }
    }

    /// A line of the given strokes (indices into the snapshot), with its cached reading if any.
    private func makeLine(_ position: Int, indices: [Int]) -> (line: NoteLine, key: LineKey?) {
        let snapshot = snapshot
        let modes = indices.map { strokeModes[snapshot.ids[$0]] ?? .auto }
        let bounds = indices.dropFirst().reduce(snapshot.bounds[indices[0]]) { $0.union(snapshot.bounds[$1]) }
        let key = recognizerVersion.map { version in
            LineKey(strokes: indices.map { snapshot.prints[$0] }, modes: modes, recognizerVersion: version)
        }
        let status = key.flatMap { corrections[$0] ?? readings[$0] }.map { reading in
            NoteLine.Status(reading, strokeIndices: indices) { snapshot.bounds[$0] }
        } ?? .pending
        return (NoteLine(id: position, bounds: bounds, strokeIndices: indices,
                         mode: InkMode.majority(of: modes), status: status), key)
    }

    /// Finds the layout and lines of the current ink, reusing readings for lines whose
    /// ink and modes are unchanged.
    private func segment() {
        let snapshot = inkIndex.snapshot(of: drawing)
        self.snapshot = snapshot
        let analysis = Log.measure("segment") { LayoutAnalyzer.analyze(snapshot.bounds, page: page) }

        var newLines: [NoteLine] = []
        var newKeys: [LineKey?] = []
        newLines.reserveCapacity(analysis.lines.count)
        for (position, indices) in analysis.lines.enumerated() {
            let (line, key) = makeLine(position, indices: indices)
            newLines.append(line)
            newKeys.append(key)
        }
        if newLines != lines { lines = newLines }
        if analysis.root != layout { layout = analysis.root }
        lineKeys = newKeys
        rebuildDocument()

        // Keep the memory cache bounded; undo may still reuse recent readings.
        if readings.count > 4 * lines.count + 64 {
            let regionKeys = readingRegions.flatMap { regionLines($0).compactMap(\.key) }
            let current = Set(newKeys.compactMap { $0 } + regionKeys)
            readings = readings.filter { current.contains($0.key) }
        }
    }

    private func rebuildDocument() {
        let rebuilt = Log.measure("document") {
            NoteDocument(title: note.title, lines: lines, layout: layout, page: page)
        }
        if rebuilt != document { document = rebuilt }
    }

    // MARK: - Recognition

    private func schedule(after delay: Duration) {
        scheduling?.cancel()
        scheduling = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            self?.queuePendingLines()
        }
    }

    /// Hands the pipeline every unread line, those on screen first.
    private func queuePendingLines() {
        guard let recognizer else { return }
        let focus = visibleRect.isNull ? CGRect(x: 0, y: 0, width: page.width, height: 1) : visibleRect
        let pending = lines.indices
            .filter { lines[$0].isPending && lineKeys[$0] != nil }
            .sorted { a, b in
                let aVisible = lines[a].bounds.intersects(focus)
                let bVisible = lines[b].bounds.intersects(focus)
                if aVisible != bVisible { return aVisible }
                return abs(lines[a].bounds.midY - focus.midY) < abs(lines[b].bounds.midY - focus.midY)
            }
        var seen = Set<LineKey>()
        var jobs: [RecognitionPipeline.Job] = []
        func add(_ key: LineKey, strokes: [Int]) {
            guard seen.insert(key).inserted else { return }
            jobs.append(RecognitionPipeline.Job(
                key: key,
                bounds: strokes.map { snapshot.bounds[$0] },
                modes: strokes.map { strokeModes[snapshot.ids[$0]] ?? .auto },
                recognizers: InkLineRecognizers(math: recognizer,
                                                strokes: strokes.map { snapshot.strokes[$0] },
                                                points: strokes.map { snapshot.points[$0] })))
        }
        // Card boxes first: you're waiting on them to add a card.
        for region in readingRegions {
            for (line, key) in regionLines(region) where line.isPending {
                if let key { add(key, strokes: line.strokeIndices) }
            }
        }
        for index in pending {
            if let key = lineKeys[index] { add(key, strokes: lines[index].strokeIndices) }
        }
        pipeline.update(jobs)
    }

    private func apply(_ reading: LineReading, for key: LineKey) {
        // A read that finishes after the user fixed the line doesn't undo the fix.
        if let fixed = corrections[key], fixed != reading { return }
        readings[key] = reading
        readingsVersion += 1
        var changed = false
        for index in lines.indices where lineKeys[index] == key {
            lines[index].status = NoteLine.Status(reading, strokeIndices: lines[index].strokeIndices) {
                self.snapshot.bounds[$0]
            }
            changed = true
        }
        guard changed else { return }
        rebuildDocument()
        readingsChanged = true
        scheduleSave()
    }

    // MARK: - Saving

    /// The first read line, for the notes list.
    private var summary: String {
        lines.lazy.compactMap(\.readingText).first { !$0.isEmpty } ?? ""
    }

    private func markInkChanged() {
        inkChanged = true
        scheduleSave()
    }

    /// Saves shortly after the last change, so writing doesn't hit the disk on every stroke.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes pending changes now, e.g. when the app moves to the background.
    ///
    /// Only ink changes (strokes and modes) count as editing the note and move it to the
    /// top of the list; new readings update its summary and cache quietly.
    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        // A deleted note can't be written to.
        guard note.modelContext != nil, !note.isDeleted, inkChanged || readingsChanged else { return }

        if inkChanged {
            let ids = Set(snapshot.ids)
            note.drawingData = drawing.dataRepresentation()
            note.strokeModes = strokeModes.filter { ids.contains($0.key) }
            note.updatedAt = .now
        }
        let summary = summary
        if note.summary != summary {
            note.summary = summary
        }
        if readingsChanged {
            let current = Set(lineKeys.compactMap { $0 })
            let toSave = readings.filter { current.contains($0.key) }
            let id = note.id
            Task { await ReadingStore.save(toSave, note: id) }
        }
        inkChanged = false
        readingsChanged = false
        if let context = note.modelContext {
            NoteRepository(context: context).save()
        }
    }
}
