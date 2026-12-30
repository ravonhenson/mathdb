import MathDBCore
import Observation
import OSLog
import PDFKit
import PencilKit
import SwiftData
import UIKit

/// Drives one open PDF: the `PDFView`, the ink canvas over each page, the Circle tool,
/// the card being made (`composer`), marks where cards came from, text selection,
/// search, and the page.
///
/// Page ink is kept in page points with the origin at the page's top left
/// (`PDFItem.pageInk`), and scaled to each page's overlay when it's shown, so it stays put
/// whatever size PDFKit draws the page at.
@MainActor
@Observable
final class PDFReaderController: NSObject {
    enum Tool: String, CaseIterable, Identifiable {
        /// Scroll and select text.
        case select
        /// Write on the page with Apple Pencil.
        case pen
        /// Circle text on a page to put it on the card being made.
        case circle

        var id: Self { self }

        var title: String {
            switch self {
            case .select: "Select"
            case .pen: "Pen"
            case .circle: "Circle"
            }
        }

        var systemImage: String {
            switch self {
            case .select: "text.cursor"
            case .pen: "pencil.tip"
            case .circle: "lasso"
            }
        }
    }

    let item: PDFItem
    @ObservationIgnored let pdfView = PDFView()
    private(set) var document: PDFDocument?
    /// Counting from 0.
    private(set) var currentPage = 0
    var tool: Tool = .select {
        didSet { applyTool() }
    }
    /// The card being made, while the composer is open.
    private(set) var composer: CardComposer?
    /// Reads circled math into LaTeX; nil when the app has no math server. Scenarios
    /// put in a stand-in.
    var mathReader: (any PrintedMathReading)? = MathServerClient.configured
    /// The selected text, if any (Select tool).
    private(set) var selectedText: String?
    private(set) var searchResults: [PDFSelection] = []
    private(set) var searchIndex = 0
    private(set) var canUndo = false
    private(set) var canRedo = false

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var ink: [Int: PKDrawing]
    @ObservationIgnored private var canvases: [Int: PKCanvasView] = [:]
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private lazy var circleGesture = UIPanGestureRecognizer(target: self, action: #selector(handleCircle(_:)))
    @ObservationIgnored private let circleLayer = CAShapeLayer()
    @ObservationIgnored private var circlePoints: [CGPoint] = []
    /// Where the stroke being circled touched down (the pan reports only from where it began).
    @ObservationIgnored fileprivate var circleTouchDown: CGPoint?
    /// Annotation `userName`s for marks; these never go into the file.
    private static let cardMark = "mathdb:card"
    private static let draftMark = "mathdb:draft"

    init(item: PDFItem, context: ModelContext) {
        self.item = item
        self.context = context
        ink = item.pageInk
        super.init()
        document = PDFStore.document(for: item)
        configure()
    }

    private func configure() {
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.autoScales = true
        pdfView.backgroundColor = UIColor(white: 0.86, alpha: 1)
        pdfView.pageOverlayViewProvider = self
        pdfView.document = document

        circleLayer.fillColor = UIColor.systemOrange.withAlphaComponent(0.12).cgColor
        circleLayer.strokeColor = UIColor.systemOrange.cgColor
        circleLayer.lineWidth = 3
        circleLayer.lineCap = .round
        circleLayer.lineJoin = .round
        pdfView.layer.addSublayer(circleLayer)

        circleGesture.maximumNumberOfTouches = 1
        circleGesture.delegate = self
        pdfView.addGestureRecognizer(circleGesture)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .PDFViewPageChanged, object: pdfView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageChanged() }
        })
        observers.append(center.addObserver(forName: .PDFViewSelectionChanged, object: pdfView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.selectionChanged() }
        })
        refreshMarks()
        applyTool()

        let start = min(max(item.lastPageIndex, 0), max((document?.pageCount ?? 1) - 1, 0))
        currentPage = start
        DispatchQueue.main.async { [weak self] in self?.go(toPage: start) }
    }

    /// Saves and stops observing. Call when the reader closes.
    func close() {
        flush()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    // MARK: - Pages

    func go(toPage index: Int) {
        guard let page = document?.page(at: index) else { return }
        pdfView.go(to: page)
        currentPage = index
    }

    private func pageChanged() {
        guard let document, let page = pdfView.currentPage else { return }
        currentPage = document.index(for: page)
        if item.lastPageIndex != currentPage {
            item.lastPageIndex = currentPage
            scheduleSave()
        }
    }

    // MARK: - Tools

    private func applyTool() {
        pdfView.isInMarkupMode = tool == .pen
        for canvas in canvases.values {
            canvas.isUserInteractionEnabled = tool == .pen
        }
        circleGesture.isEnabled = tool == .circle
        // With "Only Draw with Apple Pencil" on, the Pencil circles and a finger scrolls;
        // otherwise one finger circles and two scroll.
        let pencilOnly = UIPencilInteraction.prefersPencilOnlyDrawing || Self.debugFingerIsPencil
        let pencil: UITouch.TouchType = Self.debugFingerIsPencil ? .direct : .pencil
        let touches: [UITouch.TouchType] = pencilOnly ? [pencil] : [.pencil, .direct]
        circleGesture.allowedTouchTypes = touches.map { NSNumber(value: $0.rawValue) }
        // The page's own pan must not race the circle: with the Pencil circling it takes
        // fingers only (a Pencil stroke that starts downward used to scroll the page
        // instead); with fingers circling too, it takes two.
        let circling = tool == .circle
        let all: [UITouch.TouchType] = [.direct, .pencil, .indirectPointer]
        let scrollTouches = circling && pencilOnly ? all.filter { $0 != pencil } : all
        scrollView?.panGestureRecognizer.allowedTouchTypes = scrollTouches.map { NSNumber(value: $0.rawValue) }
        scrollView?.panGestureRecognizer.minimumNumberOfTouches = circling && !pencilOnly ? 2 : 1
        if tool != .select { pdfView.clearSelection() }
    }

    private var scrollView: UIScrollView? {
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(pdfView)
    }

    // MARK: - Making cards

    /// Opens the composer on a new card and picks the Circle tool.
    func startCard() {
        if composer == nil { composer = makeComposer() }
        tool = .circle
    }

    private func makeComposer() -> CardComposer {
        mathReader?.warmUp()
        return CardComposer(pdf: item, mathReader: mathReader)
    }

    func closeComposer() {
        composer?.close()
        composer = nil
        if tool == .circle { tool = .select }
        refreshMarks()
    }

    /// Puts the selected text on the current side of the card (starting one if needed).
    func takeSelection() {
        guard let document, let selection = pdfView.currentSelection, let page = selection.pages.first,
              let text = selection.string else { return }
        let bounds = selection.bounds(for: page)
        if composer == nil { composer = makeComposer() }
        composer?.take(CardText.printed(text),
                       from: PDFSource(pdfID: item.id, pageIndex: document.index(for: page),
                                       rect: PDFStore.topLeft(bounds, on: page)))
        pdfView.clearSelection()
        refreshMarks()
    }

    /// A circle drawn over the view: the text inside it, on the page under its middle.
    private func take(circled rect: CGRect) {
        guard rect.width >= 12, rect.height >= 12, let document,
              let page = pdfView.page(for: CGPoint(x: rect.midX, y: rect.midY), nearest: true) else { return }
        let pageRect = pdfView.convert(rect, to: page)
        if composer == nil { composer = makeComposer() }
        composer?.take(circle: PDFStore.text(in: pageRect, on: page),
                       picture: { PDFStore.png(of: pageRect, on: page) },
                       from: PDFSource(pdfID: item.id, pageIndex: document.index(for: page),
                                       rect: PDFStore.topLeft(pageRect, on: page)))
        refreshMarks()
    }

    @objc private func handleCircle(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: pdfView)
        switch gesture.state {
        case .began:
            // It begins only once the stroke has moved a little: start where it touched down.
            circlePoints = [circleTouchDown ?? point, point]
        case .changed:
            circlePoints.append(point)
            let path = UIBezierPath()
            path.move(to: circlePoints[0])
            circlePoints.dropFirst().forEach(path.addLine(to:))
            circleLayer.path = path.cgPath
        case .ended:
            circlePoints.append(point)
            take(circled: Self.bounds(of: circlePoints))
            fallthrough
        default:
            circlePoints = []
            circleLayer.path = nil
        }
    }

    private static func bounds(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    // MARK: - Marks

    /// Marks what the card being made has taken (orange). Nothing stays marked once the
    /// card is added or the side cleared; a card's source is shown from the card instead.
    func refreshMarks() {
        guard let document else { return }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where [Self.cardMark, Self.draftMark].contains(annotation.userName) {
                page.removeAnnotation(annotation)
            }
        }
        // An outline in the side's color, so what was circled stays readable; the side
        // being filled is drawn stronger.
        let marks = (composer?.frontSources ?? []).map { ($0, true) } + (composer?.backSources ?? []).map { ($0, false) }
        for (source, isFront) in marks {
            guard let page = document.page(at: source.pageIndex) else { continue }
            let mark = PDFAnnotation(bounds: PDFStore.pageSpace(source.rect, on: page), forType: .square, withProperties: nil)
            let isActive = (composer?.side == .front) == isFront
            mark.color = CardTint.color(isFront).withAlphaComponent(isActive ? 0.9 : 0.45)
            mark.interiorColor = CardTint.color(isFront).withAlphaComponent(0.06)
            let border = PDFBorder()
            border.lineWidth = isActive ? 2.5 : 1.5
            mark.border = border
            mark.userName = Self.draftMark
            page.addAnnotation(mark)
        }
    }

    /// How many marks of each kind are on the pages (for scenarios and VoiceOver).
    var markCounts: (cards: Int, draft: Int) {
        guard let document else { return (0, 0) }
        let names = (0..<document.pageCount).flatMap { document.page(at: $0)?.annotations ?? [] }.compactMap(\.userName)
        return (names.filter { $0 == Self.cardMark }.count, names.filter { $0 == Self.draftMark }.count)
    }

    // MARK: - Selection

    private func selectionChanged() {
        let text = pdfView.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedText = (text?.isEmpty ?? true) ? nil : text
    }

    // MARK: - Search

    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let document, !query.isEmpty else {
            clearSearch()
            return
        }
        searchResults = document.findString(query, withOptions: .caseInsensitive)
        searchIndex = 0
        pdfView.highlightedSelections = searchResults
        showSearchResult()
    }

    func nextSearchResult(_ step: Int = 1) {
        guard !searchResults.isEmpty else { return }
        searchIndex = (searchIndex + step + searchResults.count) % searchResults.count
        showSearchResult()
    }

    func clearSearch() {
        searchResults = []
        searchIndex = 0
        pdfView.highlightedSelections = nil
    }

    /// The page of the shown search result, counting from 0.
    var searchResultPage: Int? {
        guard let document, searchResults.indices.contains(searchIndex),
              let page = searchResults[searchIndex].pages.first else { return nil }
        return document.index(for: page)
    }

    private func showSearchResult() {
        guard searchResults.indices.contains(searchIndex) else { return }
        let result = searchResults[searchIndex]
        pdfView.go(to: result)
        if let page = searchResultPage { currentPage = page }
    }

    // MARK: - Ink

    /// The ink on a page, in page points.
    func ink(onPage index: Int) -> PKDrawing { ink[index] ?? PKDrawing() }

    func undo() {
        undoManager.undo()
        updateUndoState()
    }

    func redo() {
        undoManager.redo()
        updateUndoState()
    }

    private func updateUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    /// Replaces a page's ink, undoably.
    private func setInk(_ drawing: PKDrawing, onPage index: Int, from previous: PKDrawing) {
        undoManager.registerUndo(withTarget: self) { controller in
            controller.setInk(previous, onPage: index, from: drawing)
        }
        ink[index] = drawing
        if let canvas = canvases[index] {
            isRestoring = true
            canvas.drawing = drawing.transformed(using: Self.scale(of: canvas, page: document?.page(at: index)))
            isRestoring = false
        }
        updateUndoState()
        save()
    }

    private static func scale(of canvas: UIView, page: PDFPage?) -> CGAffineTransform {
        guard let page else { return .identity }
        let width = page.bounds(for: .mediaBox).width
        guard width > 0, canvas.bounds.width > 0 else { return .identity }
        let factor = canvas.bounds.width / width
        return CGAffineTransform(scaleX: factor, y: factor)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    private func save() {
        item.pageInk = ink
        item.updatedAt = .now
        scheduleSave()
    }

    private func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard item.modelContext != nil, !item.isDeleted else { return }
        do {
            try context.save()
        } catch {
            Log.persistence.error("Couldn't save a PDF: \(error)")
        }
    }

    // MARK: - Scenario hooks

    #if DEBUG
    /// Writes `drawing` (page points) on a shown page as if drawn there.
    func debugDraw(_ drawing: PKDrawing, onPage index: Int) -> Bool {
        guard let canvas = canvases[index] else { return false }
        let previous = canvas.drawing
        var combined = previous
        combined.append(drawing.transformed(using: Self.scale(of: canvas, page: document?.page(at: index))))
        canvas.drawing = combined
        if canvas.drawing == previous { return false }
        return true
    }

    /// Debug: set the gestures up as with "Only Draw with Apple Pencil" on, a finger
    /// standing in for the Pencil, so UI tests (which can't send Pencil touches) see the
    /// same contention between circling and scrolling.
    static var debugFingerIsPencil: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-fingerIsPencil")
        #else
        false
        #endif
    }

    /// Circles `rect` (page points, top-left origin) of a page.
    func debugCircle(_ rect: CGRect, onPage index: Int) {
        guard let page = document?.page(at: index) else { return }
        go(toPage: index)
        pdfView.layoutIfNeeded()
        take(circled: pdfView.convert(PDFStore.pageSpace(rect, on: page), from: page))
    }

    /// What a touch at `rect`'s middle (page points, top-left) would reach, for finding
    /// why a circle doesn't start: the hit view, and every gesture on the way.
    func debugTouchReport(at rect: CGRect, onPage index: Int) -> String {
        guard let page = document?.page(at: index) else { return "no page" }
        let point = pdfView.convert(PDFStore.pageSpace(rect, on: page), from: page)
        let center = CGPoint(x: point.midX, y: point.midY)
        let hit = pdfView.hitTest(center, with: nil)
        var chain: [String] = []
        var view = hit
        while let current = view {
            let gestures = (current.gestureRecognizers ?? []).map {
                "\(type(of: $0))\($0.isEnabled ? "" : "(off)")\($0 === circleGesture ? "*CIRCLE*" : "")"
            }
            chain.append("\(type(of: current))\(current.isUserInteractionEnabled ? "" : "(no touch)")[\(gestures.joined(separator: ","))]")
            if current === pdfView { break }
            view = current.superview
        }
        return "tool=\(tool) circleOn=\(circleGesture.isEnabled) state=\(circleGesture.state.rawValue) annotations=\(page.annotations.map { "\($0.type ?? "?")" }) chain: " + chain.joined(separator: " <- ")
    }

    /// Selects the first match of `text`.
    func debugSelect(_ text: String) -> Bool {
        guard let match = document?.findString(text, withOptions: .caseInsensitive).first else { return false }
        pdfView.setCurrentSelection(match, animate: false)
        selectionChanged()
        return selectedText != nil
    }

    var debugVisibleCanvasPages: [Int] { canvases.keys.sorted() }
    #endif
}

// MARK: - Page overlays

extension PDFReaderController: PDFPageOverlayViewProvider {
    nonisolated func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        MainActor.assumeIsolated {
            guard let document else { return nil }
            let index = document.index(for: page)
            let canvas = canvases[index] ?? PKCanvasView()
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.drawingPolicy = .pencilOnly
            canvas.tool = PKInkingTool(.pen, color: .systemRed, width: 3)
            canvas.delegate = self
            canvas.isUserInteractionEnabled = tool == .pen
            canvases[index] = canvas
            return canvas
        }
    }

    nonisolated func pdfView(_ pdfView: PDFView, willDisplayOverlayView overlayView: UIView, for page: PDFPage) {
        MainActor.assumeIsolated {
            guard let document, let canvas = overlayView as? PKCanvasView else { return }
            let index = document.index(for: page)
            isRestoring = true
            canvas.drawing = ink(onPage: index).transformed(using: Self.scale(of: canvas, page: page))
            isRestoring = false
        }
    }

    nonisolated func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
        MainActor.assumeIsolated {
            guard let document else { return }
            canvases[document.index(for: page)] = nil
        }
    }
}

extension PDFReaderController: PKCanvasViewDelegate {
    nonisolated func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        MainActor.assumeIsolated {
            guard !isRestoring, let index = canvases.first(where: { $0.value === canvasView })?.key else { return }
            let inverse = Self.scale(of: canvasView, page: document?.page(at: index)).inverted()
            let drawing = canvasView.drawing.transformed(using: inverse)
            let previous = ink(onPage: index)
            guard drawing != previous else { return }
            undoManager.registerUndo(withTarget: self) { controller in
                controller.setInk(previous, onPage: index, from: drawing)
            }
            ink[index] = drawing
            updateUndoState()
            save()
        }
    }
}

extension PDFReaderController: UIGestureRecognizerDelegate {
    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            if gestureRecognizer === circleGesture { circleTouchDown = touch.location(in: pdfView) }
        }
        return true
    }
}
