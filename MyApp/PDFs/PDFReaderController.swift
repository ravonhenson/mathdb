import Observation
import OSLog
import PDFKit
import PencilKit
import SwiftData
import UIKit

/// Drives one open PDF: the `PDFView`, the ink canvas over each page, the Note Box
/// gesture, the marks over noted portions, text selection, search, and the page.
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
        /// Drag a box over any part of a page to add a note about it.
        case box

        var id: Self { self }

        var title: String {
            switch self {
            case .select: "Select"
            case .pen: "Pen"
            case .box: "Note Box"
            }
        }

        var systemImage: String {
            switch self {
            case .select: "text.cursor"
            case .pen: "pencil.tip"
            case .box: "rectangle.dashed"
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
    /// The selected text, if any (Select tool).
    private(set) var selectedText: String?
    private(set) var searchResults: [PDFSelection] = []
    private(set) var searchIndex = 0
    private(set) var canUndo = false
    private(set) var canRedo = false

    /// A portion was picked (a box drawn, or Add Note on a selection).
    @ObservationIgnored var onPortion: ((PDFStore.Portion) -> Void)?
    /// A noted portion was tapped.
    @ObservationIgnored var onOpenNote: ((UUID) -> Void)?

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var ink: [Int: PKDrawing]
    @ObservationIgnored private var canvases: [Int: PKCanvasView] = [:]
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private lazy var boxGesture = UIPanGestureRecognizer(target: self, action: #selector(handleBox(_:)))
    @ObservationIgnored private lazy var tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
    @ObservationIgnored private let boxLayer = CAShapeLayer()
    @ObservationIgnored private var boxStart: CGPoint?
    /// Annotation `userName` prefix marking a note's portion; these never go into the file.
    private static let markPrefix = "pdfnote:"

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

        boxLayer.fillColor = UIColor.systemYellow.withAlphaComponent(0.15).cgColor
        boxLayer.strokeColor = UIColor.systemOrange.cgColor
        boxLayer.lineDashPattern = [6, 4]
        boxLayer.lineWidth = 2
        pdfView.layer.addSublayer(boxLayer)

        boxGesture.maximumNumberOfTouches = 1
        boxGesture.delegate = self
        boxGesture.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber,
                                        UITouch.TouchType.pencil.rawValue as NSNumber]
        pdfView.addGestureRecognizer(boxGesture)
        tapGesture.delegate = self
        pdfView.addGestureRecognizer(tapGesture)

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
        boxGesture.isEnabled = tool == .box
        tapGesture.isEnabled = tool == .select
        // In Note Box, one finger draws the box and two scroll.
        scrollView?.panGestureRecognizer.minimumNumberOfTouches = tool == .box ? 2 : 1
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

    // MARK: - Selection and notes

    private func selectionChanged() {
        let text = pdfView.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedText = (text?.isEmpty ?? true) ? nil : text
    }

    /// Adds a note about the selected text (on its first page).
    func addNoteFromSelection() {
        guard let document, let selection = pdfView.currentSelection, let page = selection.pages.first,
              let text = selectedText else { return }
        let bounds = selection.bounds(for: page).insetBy(dx: -2, dy: -2)
        let portion = PDFStore.portion(of: page, in: document, pageRect: bounds, isTextSelection: true, text: text)
        pdfView.clearSelection()
        onPortion?(portion)
    }

    /// Shows a light mark over each note's portion.
    func refreshMarks() {
        guard let document else { return }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where annotation.userName?.hasPrefix(Self.markPrefix) == true {
                page.removeAnnotation(annotation)
            }
        }
        for note in item.notes {
            guard let page = document.page(at: note.pageIndex) else { continue }
            let mark = PDFAnnotation(bounds: PDFStore.pageSpace(note.rect, on: page), forType: .highlight, withProperties: nil)
            mark.color = (note.cardID == nil ? UIColor.systemYellow : UIColor.systemBlue).withAlphaComponent(0.35)
            mark.userName = Self.markPrefix + note.id.uuidString
            page.addAnnotation(mark)
        }
    }

    /// The notes marked on the page shown, by id (for scenarios and VoiceOver).
    var markedNoteIDs: [UUID] {
        guard let document else { return [] }
        return (0..<document.pageCount).flatMap { index in
            (document.page(at: index)?.annotations ?? []).compactMap { annotation in
                annotation.userName.flatMap { name in
                    name.hasPrefix(Self.markPrefix) ? UUID(uuidString: String(name.dropFirst(Self.markPrefix.count))) : nil
                }
            }
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        tap(at: gesture.location(in: pdfView))
    }

    private func tap(at point: CGPoint) {
        guard tool == .select, let page = pdfView.page(for: point, nearest: false) else { return }
        let location = pdfView.convert(point, to: page)
        let hit = page.annotations.last { annotation in
            annotation.userName?.hasPrefix(Self.markPrefix) == true && annotation.bounds.contains(location)
        }
        if let name = hit?.userName, let id = UUID(uuidString: String(name.dropFirst(Self.markPrefix.count))) {
            onOpenNote?(id)
        }
    }

    // MARK: - Note Box

    @objc private func handleBox(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: pdfView)
        switch gesture.state {
        case .began:
            boxStart = point
        case .changed:
            guard let start = boxStart else { return }
            boxLayer.path = UIBezierPath(rect: Self.rect(start, point)).cgPath
        case .ended:
            if let start = boxStart { finishBox(Self.rect(start, point)) }
            fallthrough
        default:
            boxStart = nil
            boxLayer.path = nil
        }
    }

    private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// A box drawn over the view becomes a portion of the page under its center.
    private func finishBox(_ rect: CGRect) {
        guard rect.width >= 12, rect.height >= 12, let document,
              let page = pdfView.page(for: CGPoint(x: rect.midX, y: rect.midY), nearest: true) else { return }
        let pageRect = pdfView.convert(rect, to: page)
        onPortion?(PDFStore.portion(of: page, in: document, pageRect: pageRect, isTextSelection: false))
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

    /// Draws a Note Box over `rect` (page points, top-left origin) of a page.
    func debugBox(_ rect: CGRect, onPage index: Int) {
        guard let page = document?.page(at: index) else { return }
        finishBox(pdfView.convert(PDFStore.pageSpace(rect, on: page), from: page))
    }

    /// Selects the first match of `text`.
    func debugSelect(_ text: String) -> Bool {
        guard let match = document?.findString(text, withOptions: .caseInsensitive).first else { return false }
        pdfView.setCurrentSelection(match, animate: false)
        selectionChanged()
        return selectedText != nil
    }

    /// Taps the middle of a note's mark.
    func debugTapNote(_ note: PDFNote) {
        guard let page = document?.page(at: note.pageIndex) else { return }
        go(toPage: note.pageIndex)
        pdfView.layoutIfNeeded()
        let center = PDFStore.pageSpace(note.rect, on: page)
        tap(at: pdfView.convert(CGPoint(x: center.midX, y: center.midY), from: page))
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
        MainActor.assumeIsolated { gestureRecognizer === tapGesture }
    }
}
