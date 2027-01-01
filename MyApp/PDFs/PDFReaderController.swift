import MathDBCore
import Observation
import OSLog
import PDFKit
import PencilKit
import SwiftData
import UIKit

/// Drives one open PDF: the `PDFView`, the ink canvas over each page, the Circle tool,
/// the card being made (`composer`), highlights (`marks`), postils, text selection,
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
        /// Erase whole strokes of that writing. Never touches the PDF or card marks.
        case eraser
        /// Circle text on a page to put it on the card being made.
        case circle
        /// Circle part of a page to ask Claude about it.
        case ask

        var id: Self { self }

        var title: String {
            switch self {
            case .select: "Select"
            case .pen: "Pen"
            case .eraser: "Eraser"
            // One tool to the reader: a circle goes on the card being made, else to Claude.
            case .circle, .ask: "Circle"
            }
        }

        var systemImage: String {
            switch self {
            case .select: "cursorarrow"
            case .pen: "pencil"
            case .eraser: "eraser"
            case .circle, .ask: "lasso"
            }
        }

        /// Whether a drag on the page circles something.
        var circles: Bool { self == .circle || self == .ask }

        /// What the Pencil does on the pages' canvases; nil when this tool leaves the ink alone.
        var pageTool: PageTool? {
            switch self {
            case .pen: .pen
            case .eraser: .eraser
            case .select, .circle, .ask: nil
            }
        }
    }

    /// One change to a page's ink, for Undo. An eraser drag changes the ink once per
    /// stroke it reaches; those all go into one of these.
    private final class InkStep {
        let page: Int
        let before: PKDrawing
        var after: PKDrawing

        init(page: Int, before: PKDrawing, after: PKDrawing) {
            self.page = page
            self.before = before
            self.after = after
        }
    }

    let item: PDFItem
    @ObservationIgnored let pdfView = PDFView()
    private(set) var document: PDFDocument?
    /// Counting from 0.
    private(set) var currentPage = 0
    var tool: Tool = .select {
        didSet {
            eraserSwitch.picked(tool)
            applyTool()
        }
    }
    /// The tools to offer. Four fit the toolbar on an iPad mini in portrait; a fifth pushes
    /// Make Cards out. So circling is for the card while one is being made, else to ask.
    var tools: [Tool] { [.select, .pen, .eraser, composer == nil ? .ask : .circle] }
    /// Whether the composer's writing page is open. iPadOS sends a Pencil double-tap to
    /// every canvas on screen, so the reader leaves it to that page meanwhile.
    @ObservationIgnored var isComposerPageOpen = false {
        didSet { updatePencilInteraction() }
    }
    private func updatePencilInteraction() {
        pencilInteraction.isEnabled = !isComposerPageOpen && postilEditor == nil
    }
    /// The card being made, while the composer is open.
    private(set) var composer: CardComposer?
    /// Reads circled math into LaTeX; nil when the app has no math server. Scenarios
    /// put in a stand-in.
    var mathReader: (any PrintedMathReading)? = MathServerClient.configured
    /// The selected text, if any (Select tool).
    private(set) var selectedText: String?
    /// Looks things up in this PDF off the main actor (contents, pages, search).
    @ObservationIgnored let book: PDFBook
    private(set) var searchResults = BookSearchResults()
    private(set) var searchIndex = 0
    private(set) var isSearching = false
    /// The last search matched nothing.
    private(set) var foundNothing = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// The pages whose results are highlighted.
    @ObservationIgnored private var highlightedPages: ClosedRange<Int>?
    /// The PDF's highlights, in reading order.
    private(set) var marks: [PDFMarkContent] = []
    /// The PDF's postils, in reading order.
    private(set) var postils: [PostilContent] = []
    /// The postil being written or changed, if one is open.
    private(set) var postilEditor: PostilEditor? {
        didSet { updatePencilInteraction() }
    }
    /// Where each page's postil markers are, in page points from the page's top left.
    @ObservationIgnored private var postilMarkers: [Int: [(id: UUID, rect: CGRect)]] = [:]
    @ObservationIgnored private lazy var postilTap = UITapGestureRecognizer(target: self, action: #selector(handlePostilTap(_:)))
    /// The conversation with Claude about this PDF.
    @ObservationIgnored private(set) lazy var chat = ChatModel(item: item, store: context) { [unowned self] in
        try await pageView(part: $0, includesWriting: $1, postils: $2)
    } toolbox: { [unowned self] in
        ReaderToolbox(controller: self, store: context)
    }
    /// Whether the book is out of sight, behind the postils or the conversation.
    @ObservationIgnored var isBookHidden = false
    private(set) var canUndo = false
    private(set) var canRedo = false

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var ink: [Int: PKDrawing]
    @ObservationIgnored private var canvases: [Int: PKCanvasView] = [:]
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var isRestoring = false
    /// Whether the Pencil stroke under way, or the last one, erases.
    @ObservationIgnored private var isErasing = false
    /// What the current eraser drag has done so far.
    @ObservationIgnored private var eraseStep: InkStep?
    @ObservationIgnored private var eraserSwitch = EraserSwitch(eraser: Tool.eraser, previous: .pen)
    @ObservationIgnored private lazy var pencilDelegate = PencilDelegate { [unowned self] in switchEraser() }
    @ObservationIgnored private lazy var pencilInteraction = UIPencilInteraction(delegate: pencilDelegate)
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private lazy var circleGesture = UIPanGestureRecognizer(target: self, action: #selector(handleCircle(_:)))
    @ObservationIgnored private let circleLayer = CAShapeLayer()
    @ObservationIgnored private var circlePoints: [CGPoint] = []
    /// Where the stroke being circled touched down (the pan reports only from where it began).
    @ObservationIgnored fileprivate var circleTouchDown: CGPoint?
    /// What's on the pages now, by page: kept so `refreshMarks` can leave the rest alone.
    @ObservationIgnored private var drawnMarks: [Int: [DrawnMark]] = [:]
    @ObservationIgnored private var annotations: [Int: [PDFAnnotation]] = [:]
    /// The pages the last `refreshMarks` touched.
    @ObservationIgnored private(set) var lastRedrawnPages: [Int] = []
    /// Annotation `userName`s for marks; these never go into the file.
    private static let draftMark = PDFStore.markPrefix + "draft"
    private static let highlightMark = PDFStore.markPrefix + "highlight"
    private static let askMark = PDFStore.markPrefix + "ask"
    private static let postilMark = PDFStore.markPrefix + "postil"
    static let postilColor = UIColor.systemTeal
    static let askColor = UIColor.systemPurple
    private static let pen = PKInkingTool(.pen, color: .systemRed, width: 3)

    init(item: PDFItem, context: ModelContext) {
        self.item = item
        self.context = context
        ink = item.pageInk
        book = PDFBook(url: item.fileURL)
        super.init()
        marks = item.marks.map(\.content).sorted(by: Self.isBefore)
        postils = item.postils.map(\.content).sorted(by: Self.isBefore)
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

        circleLayer.lineWidth = 3
        circleLayer.lineCap = .round
        circleLayer.lineJoin = .round
        pdfView.layer.addSublayer(circleLayer)

        circleGesture.maximumNumberOfTouches = 1
        circleGesture.delegate = self
        pdfView.addGestureRecognizer(circleGesture)
        pdfView.addInteraction(pencilInteraction)
        postilTap.delegate = self
        pdfView.addGestureRecognizer(postilTap)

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
        finishPostil()
        flush()
        chat.close()
        searchTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    // MARK: - Pages

    func go(toPage index: Int) {
        guard let page = document?.page(at: index) else { return }
        pdfView.go(to: page)
        currentPage = index
    }

    /// A page's number, with the printed one where it differs.
    func pageNumber(_ index: Int) -> BookPageNumber {
        BookPageNumber(index: index, label: document?.page(at: index)?.label)
    }

    /// "Page 24 (43 of 566)".
    var currentPageText: String { pageNumber(currentPage).text(of: document?.pageCount ?? 0) }

    private func pageChanged() {
        guard let document, let page = pdfView.currentPage else { return }
        currentPage = document.index(for: page)
        highlightResults()
        if item.lastPageIndex != currentPage {
            item.lastPageIndex = currentPage
            scheduleSave()
        }
    }

    // MARK: - Tools

    private func applyTool() {
        pdfView.isInMarkupMode = tool.pageTool != nil
        canvases.values.forEach(applyTool(to:))
        circleGesture.isEnabled = tool.circles
        let circleColor = tool == .ask ? Self.askColor : .systemOrange
        circleLayer.strokeColor = circleColor.cgColor
        circleLayer.fillColor = circleColor.withAlphaComponent(0.12).cgColor
        // With "Only Draw with Apple Pencil" on, the Pencil circles and a finger scrolls;
        // otherwise one finger circles and two scroll.
        let pencilOnly = UIPencilInteraction.prefersPencilOnlyDrawing || Self.debugFingerIsPencil
        let pencil: UITouch.TouchType = Self.debugFingerIsPencil ? .direct : .pencil
        let touches: [UITouch.TouchType] = pencilOnly ? [pencil] : [.pencil, .direct]
        circleGesture.allowedTouchTypes = touches.map { NSNumber(value: $0.rawValue) }
        // A marker opens with a finger, whatever the tool; with the Pencil only when it isn't writing.
        postilTap.allowedTouchTypes = (tool == .select ? [.direct, .pencil, .indirectPointer] : Self.debugFingerIsPencil ? [] : [.direct])
            .map { (type: UITouch.TouchType) in NSNumber(value: type.rawValue) }
        // The page's own pan must not race the circle: with the Pencil circling it takes
        // fingers only (a Pencil stroke that starts downward used to scroll the page
        // instead); with fingers circling too, it takes two.
        let circling = tool.circles
        let all: [UITouch.TouchType] = [.direct, .pencil, .indirectPointer]
        let scrollTouches = circling && pencilOnly ? all.filter { $0 != pencil } : all
        scrollView?.panGestureRecognizer.allowedTouchTypes = scrollTouches.map { NSNumber(value: $0.rawValue) }
        scrollView?.panGestureRecognizer.minimumNumberOfTouches = circling && !pencilOnly ? 2 : 1
        if tool != .select { pdfView.clearSelection() }
    }

    private func applyTool(to canvas: PKCanvasView) {
        canvas.isUserInteractionEnabled = tool.pageTool != nil
        if let pageTool = tool.pageTool { canvas.tool = pageTool.pencilKitTool(pen: Self.pen) }
    }

    /// The Pencil's double-tap or squeeze: to the eraser, then back to the tool before it.
    private func switchEraser() {
        tool = eraserSwitch.next(after: tool)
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
        // A double-tap on the eraser mustn't go back to circling for a card that's gone.
        if eraserSwitch.previous == .circle { eraserSwitch.picked(.select) }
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

    /// A circle drawn over the view, on the page under its middle: with no card being made it goes
    /// with the next message to Claude, else its text goes on the card.
    private func take(circled rect: CGRect) {
        guard rect.width >= 12, rect.height >= 12, let document,
              let page = pdfView.page(for: CGPoint(x: rect.midX, y: rect.midY), nearest: true) else { return }
        let pageRect = pdfView.convert(rect, to: page)
        if tool == .ask { return ask(about: pageRect, on: page, index: document.index(for: page)) }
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

    /// One annotation's look and place.
    private struct DrawnMark: Equatable {
        enum Style: Equatable {
            case highlight
            case ask
            /// Taken by the card being made; the side being filled is drawn stronger.
            case draft(isFront: Bool, isActive: Bool)
            /// Text a postil is linked to.
            case postilText(isOpen: Bool)
            /// A postil's marker in the margin.
            case postil(isOpen: Bool)
        }
        var style: Style
        /// Page points from the page's top left.
        var rect: CGRect
    }

    /// Shows the highlights, the postils (a line under their text and a marker in the
    /// margin), the part Claude will be asked about (outlined until the message
    /// is sent), and what the card being made has taken (outlined in its
    /// side's color until the card is added or the side cleared). Redraws only the pages
    /// where that changed.
    func refreshMarks() {
        guard let document else { return }
        var wanted: [Int: [DrawnMark]] = [:]
        for mark in marks {
            wanted[mark.pageIndex, default: []] += mark.areas.map { DrawnMark(style: .highlight, rect: $0) }
        }
        postilMarkers = [:]
        for (index, postils) in Dictionary(grouping: shownPostils, by: \.pageIndex) {
            guard let page = document.page(at: index) else { continue }
            let rects = Self.markerRects(for: postils, on: page)
            postilMarkers[index] = zip(postils, rects).map { ($0.id, $1) }
            for (postil, rect) in zip(postils, rects) {
                let isOpen = postil.id == postilEditor?.id
                wanted[index, default: []] += postil.areas.map { DrawnMark(style: .postilText(isOpen: isOpen), rect: $0) }
                wanted[index, default: []].append(DrawnMark(style: .postil(isOpen: isOpen), rect: rect))
            }
        }
        if let part = chat.part {
            wanted[part.pageIndex, default: []].append(DrawnMark(style: .ask, rect: part.area))
        }
        for (sources, isFront) in [(composer?.frontSources ?? [], true), (composer?.backSources ?? [], false)] {
            let isActive = (composer?.side == .front) == isFront
            for source in sources {
                wanted[source.pageIndex, default: []].append(DrawnMark(style: .draft(isFront: isFront, isActive: isActive), rect: source.rect))
            }
        }
        lastRedrawnPages = PageChanges.pages(from: drawnMarks, to: wanted)
        for index in lastRedrawnPages {
            guard let page = document.page(at: index) else { continue }
            annotations[index]?.forEach(page.removeAnnotation)
            annotations[index] = wanted[index]?.flatMap { Self.annotations(for: $0, on: page) }
            annotations[index]?.forEach(page.addAnnotation)
        }
        drawnMarks = wanted
    }

    private static func annotations(for mark: DrawnMark, on page: PDFPage) -> [PDFAnnotation] {
        let bounds = PDFStore.pageSpace(mark.rect, on: page)
        switch mark.style {
        case .highlight, .ask, .draft: return [annotation(for: mark, on: page)]
        case .postilText(let isOpen): return postilText(bounds, isOpen: isOpen)
        case .postil(let isOpen): return postilMarker(bounds, isOpen: isOpen)
        }
    }

    /// A tint and a line under text a postil is linked to.
    private static func postilText(_ bounds: CGRect, isOpen: Bool) -> [PDFAnnotation] {
        let tint = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        tint.color = postilColor.withAlphaComponent(isOpen ? 0.3 : 0.12)
        let line = PDFAnnotation(bounds: bounds, forType: .underline, withProperties: nil)
        line.color = postilColor
        tint.userName = postilMark + "-text"
        line.userName = postilMark + "-text"
        return [tint, line]
    }

    /// A little note with lines of writing on it, filled while it's open. Only level and
    /// upright lines: PDFKit draws annotations at 72 dpi, where slanted ones look jagged.
    private static func postilMarker(_ bounds: CGRect, isOpen: Bool) -> [PDFAnnotation] {
        let note = PDFAnnotation(bounds: bounds, forType: .square, withProperties: nil)
        note.color = postilColor
        note.interiorColor = isOpen ? postilColor : postilColor.withAlphaComponent(0.15)
        let border = PDFBorder()
        border.lineWidth = 1.5
        note.border = border
        note.userName = postilMark
        let writing = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        writing.color = isOpen ? .white : postilColor
        let stroke = PDFBorder()
        stroke.lineWidth = 1.5
        writing.border = stroke
        for (height, end) in [(0.7, 0.76), (0.5, 0.76), (0.3, 0.52)] {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: bounds.width * 0.24, y: bounds.height * height))
            path.addLine(to: CGPoint(x: bounds.width * end, y: bounds.height * height))
            writing.add(path)
        }
        writing.userName = postilMark + "-writing"
        return [note, writing]
    }

    private static func annotation(for mark: DrawnMark, on page: PDFPage) -> PDFAnnotation {
        let bounds = PDFStore.pageSpace(mark.rect, on: page)
        if mark.style == .highlight {
            let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
            annotation.color = UIColor.systemYellow.withAlphaComponent(0.5)
            annotation.userName = highlightMark
            return annotation
        }
        // An outline, so what was circled stays readable.
        let annotation = PDFAnnotation(bounds: bounds, forType: .square, withProperties: nil)
        let border = PDFBorder()
        if case .draft(let isFront, let isActive) = mark.style {
            annotation.color = CardTint.color(isFront).withAlphaComponent(isActive ? 0.9 : 0.45)
            annotation.interiorColor = CardTint.color(isFront).withAlphaComponent(0.06)
            border.lineWidth = isActive ? 2.5 : 1.5
            annotation.userName = draftMark
        } else {
            annotation.color = askColor.withAlphaComponent(0.8)
            annotation.interiorColor = askColor.withAlphaComponent(0.06)
            border.lineWidth = 1.5
            annotation.userName = askMark
        }
        annotation.border = border
        return annotation
    }

    #if DEBUG
    /// How many marks of each kind are drawn on the pages; a highlight is one per line.
    var markCounts: (draft: Int, highlights: Int, asks: Int) {
        guard let document else { return (0, 0, 0) }
        let names = (0..<document.pageCount).flatMap { document.page(at: $0)?.annotations ?? [] }.compactMap(\.userName)
        func count(_ name: String) -> Int { names.count { $0 == name } }
        return (count(Self.draftMark), count(Self.highlightMark), count(Self.askMark))
    }

    /// How many postil markers are drawn on the pages.
    var postilMarkerCount: Int {
        guard let document else { return 0 }
        return (0..<document.pageCount).flatMap { document.page(at: $0)?.annotations ?? [] }.count { $0.userName == Self.postilMark }
    }
    #endif

    // MARK: - Highlights

    /// Highlights the selected text: one mark per page it's on.
    func highlightSelection() {
        let new = marksFromSelection()
        guard !new.isEmpty else { return }
        setMarks(Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) }))
        pdfView.clearSelection()
    }

    private func marksFromSelection() -> [PDFMarkContent] { pdfView.currentSelection.map(marks(from:)) ?? [] }

    private func marks(from selection: PDFSelection) -> [PDFMarkContent] {
        guard let document else { return [] }
        let lines = selection.selectionsByLine()
        return selection.pages.compactMap { page in
            let onPage = lines.filter { $0.pages.contains(page) }
            let areas = onPage.map { PDFStore.topLeft($0.bounds(for: page), on: page) }.filter { $0.width > 0 && $0.height > 0 }
            guard !areas.isEmpty else { return nil }
            return PDFMarkContent(pageIndex: document.index(for: page), areas: areas,
                                  text: CardText.joinedLines(onPage.compactMap(\.string).joined(separator: "\n")))
        }
    }

    // MARK: - Postils

    /// Opens a new postil, linked to the selected text or else to the page being read. It's
    /// kept once something is in it.
    func makePostil() {
        finishPostil()
        let parts = marksFromSelection()
        var content = PostilContent(pageIndex: parts.first?.pageIndex ?? currentPage)
        if let first = parts.first {
            // Text across pages is linked where it starts, with all of it quoted.
            content.areas = first.areas
            content.quote = CardText.joinedLines(parts.map(\.text).joined(separator: "\n"))
        }
        postilEditor = PostilEditor(content, isNew: true)
        pdfView.clearSelection()
        refreshMarks()
    }

    /// Opens a postil to read or change, and shows its place.
    func openPostil(_ id: UUID) {
        guard postilEditor?.id != id else { return }
        finishPostil()
        guard let content = postils.first(where: { $0.id == id }) else { return }
        postilEditor = PostilEditor(content, isNew: false)
        show(content)
        refreshMarks()
    }

    /// Closes the open postil and keeps it, as one step to undo. An empty one is deleted,
    /// or never made.
    func finishPostil() {
        guard let editor = postilEditor else { return }
        postilEditor = nil
        guard isStored else { return editor.page.close() }
        let content = editor.content, final = content.isEmpty ? nil : content
        write([editor.id: final])
        if final != editor.original {
            undoManager.registerUndo(withTarget: self) { $0.setPostils([editor.id: editor.original]) }
            updateUndoState()
        }
        flush()
        refreshMarks()
        if final != nil, editor.isReading { keepReading(of: editor) } else { editor.page.close() }
    }

    /// Lets the handwriting of a postil just closed be read to the end.
    private func keepReading(of editor: PostilEditor) {
        let drawing = postils.first { $0.id == editor.id }?.drawingData
        Task {
            await editor.finishReading()
            editor.page.close()
            // Opened again, it's read there.
            guard isStored, postilEditor?.id != editor.id,
                  var content = postils.first(where: { $0.id == editor.id }), content.drawingData == drawing else { return }
            content.reading = editor.reading
            write([editor.id: content])
            flush()
        }
    }

    /// Call when the open postil changed: it's saved shortly after.
    func postilChanged() { scheduleSave() }

    /// Undoable.
    func deletePostil(_ id: UUID) {
        storePostilDraft()
        setPostils([id: nil])
    }

    /// Scrolls to what a postil is linked to.
    func show(_ postil: PostilContent) {
        guard let bounds = postil.bounds else { return go(toPage: postil.pageIndex) }
        show(bounds, onPage: postil.pageIndex)
    }

    // MARK: Claude's side of them

    /// Every postil as Claude is told about it, in reading order.
    var postilNotes: [PostilNote] { postils.map(note(for:)) }

    private func note(for postil: PostilContent) -> PostilNote {
        PostilNote(id: ReaderTools.shortID(postil.id), page: pageNumber(postil.pageIndex), quote: postil.quote, typed: postil.text,
                   written: postil.drawingData.isEmpty ? nil : postil.reading, isOpen: postil.id == postilEditor?.id)
    }

    /// The page a message is about when it isn't about a part: the one being read, or the
    /// open postil's while the book is out of sight.
    var pageForClaude: Int { isBookHidden ? postilEditor?.pageIndex ?? currentPage : currentPage }

    func pageRect(_ index: Int) -> CGRect {
        document?.page(at: index).map { PDFStore.topLeft($0.bounds(for: .cropBox), on: $0) } ?? .zero
    }

    /// Where words are printed on a page, however their lines break.
    func find(_ words: String, onPage index: Int) -> PDFMarkContent? {
        guard let page = document?.page(at: index), let text = page.string else { return nil }
        let pattern = words.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
        guard !pattern.isEmpty, let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
              let selection = page.selection(for: NSRange(range, in: text)) else { return nil }
        return marks(from: selection).first
    }

    /// Makes, changes or (nil) deletes postils for Claude, as one step to undo. An open one
    /// stays open, with what Claude wrote in it.
    func changePostils(_ changes: [UUID: PostilContent?]) {
        let open = postilEditor?.id
        if let open, changes.keys.contains(open) {
            // Typed since Claude looked: that's kept as a step of its own.
            finishPostil()
        }
        setPostils(changes)
        if let open, postilEditor == nil, let content = postils.first(where: { $0.id == open }) {
            postilEditor = PostilEditor(content, isNew: false)
            refreshMarks()
        }
    }

    /// Adds a step to this PDF's Undo.
    func registerUndo(_ undo: @escaping @MainActor () -> Void) {
        eraseStep = nil
        undoManager.registerUndo(withTarget: self) { _ in MainActor.assumeIsolated(undo) }
        updateUndoState()
    }

    /// The strokes' dates tell one drawing from another.
    private static func inkID(_ drawing: PKDrawing) -> String {
        "-\(drawing.strokes.count)-\(drawing.strokes.map(\.path.creationDate.timeIntervalSinceReferenceDate).reduce(0, +))"
    }

    /// Dark ink on white, at most 1200 pixels across. JPEG.
    private static func picture(ofInk data: Data) -> Data? {
        guard let ink = CardFaceView.image(of: data, scale: 2), ink.size.width > 0, ink.size.height > 0 else { return nil }
        let factor = min(1, 600 / max(ink.size.width, ink.size.height))
        let size = CGSize(width: ink.size.width * factor, height: ink.size.height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ink.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private var isStored: Bool { item.modelContext != nil && !item.isDeleted }

    /// The postils on the pages: the kept ones, and a new one being written.
    private var shownPostils: [PostilContent] {
        guard let editor = postilEditor, !postils.contains(where: { $0.id == editor.id }) else { return postils }
        return (postils + [PostilContent(id: editor.id, pageIndex: editor.pageIndex, areas: editor.areas)]).sorted(by: Self.isBefore)
    }

    /// Keeps what's in the open postil so far, without a step to undo.
    private func storePostilDraft() {
        guard let editor = postilEditor, isStored else { return }
        let content = editor.content
        write([editor.id: content.isEmpty ? nil : content])
    }

    /// Sets each postil to new content (nil deletes it), undoably as one step, and saves.
    private func setPostils(_ changes: [UUID: PostilContent?]) {
        if let editor = postilEditor, changes.keys.contains(editor.id) {
            postilEditor = nil
            editor.page.close()
        }
        var previous: [UUID: PostilContent?] = [:]
        for id in changes.keys { previous.updateValue(postils.first { $0.id == id }, forKey: id) }
        if previous != changes {
            undoManager.registerUndo(withTarget: self) { $0.setPostils(previous) }
            write(changes)
            updateUndoState()
            flush()
        }
        refreshMarks()
    }

    private func write(_ changes: [UUID: PostilContent?]) {
        eraseStep = nil
        for (id, content) in changes where postils.first(where: { $0.id == id }) != content {
            let stored = item.postils.first { $0.id == id }
            postils.removeAll { $0.id == id }
            if let content {
                postils.append(content)
                if let stored {
                    stored.content = content
                } else {
                    let postil = Postil(content)
                    context.insert(postil)
                    postil.pdf = item
                }
            } else if let stored {
                context.delete(stored)
            }
            item.updatedAt = .now
        }
        postils.sort(by: Self.isBefore)
    }

    /// Reading order: by page, those on the whole page first, then from its top.
    private static func isBefore(_ a: PostilContent, _ b: PostilContent) -> Bool {
        (Double(a.pageIndex), a.bounds?.minY ?? -1, a.createdAt) < (Double(b.pageIndex), b.bounds?.minY ?? -1, b.createdAt)
    }

    /// Each postil's marker, in the right margin beside its text, or from the top of the
    /// page; in page points from the top left.
    private static func markerRects(for postils: [PostilContent], on page: PDFPage) -> [CGRect] {
        let size = 18.0, inset = 8.0
        let area = PDFStore.topLeft(page.bounds(for: .cropBox), on: page).insetBy(dx: inset, dy: inset)
        guard area.width > size, area.height > size else { return postils.map { _ in .zero } }
        let tops = MarginPlaces.spread(postils.map { ($0.areas.first?.midY ?? area.minY + size / 2) - size / 2 },
                                       spacing: size + 6, in: area.minY...(area.maxY - size))
        return tops.map { CGRect(x: area.maxX - size, y: $0, width: size, height: size) }
    }

    /// The postil whose marker is at `point` (in the view), with room around it for a finger.
    private func postil(at point: CGPoint) -> UUID? {
        guard let document, let page = pdfView.page(for: point, nearest: false) else { return nil }
        let index = document.index(for: page)
        let hits = (postilMarkers[index] ?? []).compactMap { marker -> (id: UUID, distance: CGFloat)? in
            let rect = pdfView.convert(PDFStore.pageSpace(marker.rect, on: page), from: page)
            let reach = rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: min(0, (rect.height - 44) / 2))
            return reach.contains(point) ? (marker.id, hypot(rect.midX - point.x, rect.midY - point.y)) : nil
        }
        return hits.min { $0.distance < $1.distance }?.id
    }

    @objc private func handlePostilTap(_ gesture: UITapGestureRecognizer) {
        if let id = postil(at: gesture.location(in: pdfView)) { openPostil(id) }
    }

    // MARK: - Asking Claude

    /// Attaches the selected text to the next message. It's shown where the selection
    /// starts, with all of its text.
    func askAboutSelection() {
        let parts = marksFromSelection()
        guard let first = parts.first else { return }
        attach(first.bounds, onPage: first.pageIndex, text: CardText.joinedLines(parts.map(\.text).joined(separator: "\n")))
        pdfView.clearSelection()
    }

    /// Attaches a postil to the next message, as it is when that's sent.
    func askAboutPostil(_ id: UUID) {
        storePostilDraft()
        guard postils.contains(where: { $0.id == id }) else { return }
        chat.attach(postil: id)
    }

    /// Attaches a circled part of a page (`rect` in page space) to the next message.
    private func ask(about rect: CGRect, on page: PDFPage, index: Int) {
        let rect = rect.intersection(page.bounds(for: .cropBox))
        guard !rect.isEmpty else { return }
        attach(PDFStore.topLeft(rect, on: page), onPage: index, text: CardText.joinedLines(page.selection(for: rect)?.string ?? ""))
    }

    private func attach(_ area: CGRect, onPage index: Int, text: String) {
        guard let page = document?.page(at: index) else { return }
        chat.part = AskedPart(pageIndex: index, page: pageNumber(index), area: area, text: text,
                              preview: PDFStore.png(of: PDFStore.pageSpace(area, on: page), on: page))
    }

    /// What goes with a message to Claude: the page being read, or the one with the part
    /// asked about; its picture, text, and place in the book; and that part or the selected
    /// text. Pictures have no marks on them, and handwriting only if it's included.
    private func pageView(part: AskedPart?, includesWriting: Bool, postils attached: [UUID]) async throws -> PageView {
        storePostilDraft()
        let index = part?.pageIndex ?? pageForClaude, title = item.displayTitle
        let selected = part == nil ? selectedText : nil
        let drawing = includesWriting && !ink(onPage: index).strokes.isEmpty ? ink(onPage: index) : nil
        let page = try await book.page(at: index, ink: drawing)
        let y = part.map { Double($0.area.midY) } ?? Double(document?.page(at: index)?.bounds(for: .mediaBox).midY ?? 0)
        let sections = try await book.sections(atPage: index, y: y).map(\.title)
        let jpeg = try await PDFStore.jpeg(fromPNG: page.picture)
        var partPicture: Data?
        if let part { partPicture = try await PDFStore.jpeg(fromPNG: book.picture(of: part.area, onPage: index, ink: drawing)) }
        let writing = drawing.map(Self.inkID)
        let context = ReadingContext(bookTitle: title, pageCount: document?.pageCount ?? 0, page: page.number,
                                                sections: sections, pageText: page.text, selectedText: selected,
                                                partText: part?.text, showsWriting: drawing != nil)
        var view = PageView(context: context, picture: jpeg, partPicture: partPicture, pictureID: "\(index)\(writing ?? "")")
        view.postils = attached.compactMap { id in postils.first { $0.id == id } }.map { postil in
            AttachedPostil(note: note(for: postil), ink: Self.picture(ofInk: postil.drawingData).map { jpeg in
                ("\(postil.id.uuidString)\(Self.inkID((try? PKDrawing(data: postil.drawingData)) ?? PKDrawing()))", jpeg)
            })
        }
        return view
    }

    /// Undoable.
    func deleteMark(_ id: UUID) { setMarks([id: nil]) }

    /// Scrolls to a mark, with what's above it.
    func show(_ mark: PDFMarkContent) { show(mark.bounds, onPage: mark.pageIndex) }

    private func show(_ area: CGRect, onPage index: Int) {
        guard let page = document?.page(at: index) else { return }
        pdfView.go(to: page)
        // A third of the way down, as far as the document goes: at the top, the next page
        // would take up the middle of the view when pages are small, and count as the one
        // being read. PDFKit's own `go(to:on:)` won't scroll above the page's edge.
        pdfView.layoutIfNeeded()
        if let scrollView {
            let place = pdfView.convert(PDFStore.pageSpace(area, on: page), from: page)
            let inset = scrollView.adjustedContentInset
            let lowest = max(scrollView.contentSize.height + inset.bottom - scrollView.bounds.height, -inset.top)
            let y = scrollView.contentOffset.y + place.minY - pdfView.bounds.height / 3
            scrollView.contentOffset.y = min(max(y, -inset.top), lowest)
        }
        currentPage = index
    }

    /// Sets each mark to new content (nil deletes it), undoably as one step, and saves.
    private func setMarks(_ changes: [UUID: PDFMarkContent?]) {
        var previous: [UUID: PDFMarkContent?] = [:]
        for id in changes.keys { previous.updateValue(marks.first { $0.id == id }, forKey: id) }
        guard previous != changes else { return }
        eraseStep = nil
        undoManager.registerUndo(withTarget: self) { $0.setMarks(previous) }
        for (id, content) in changes {
            let stored = item.marks.first { $0.id == id }
            marks.removeAll { $0.id == id }
            if let content {
                marks.append(content)
                if let stored {
                    stored.content = content
                } else {
                    let mark = PDFMark(content)
                    context.insert(mark)
                    mark.pdf = item
                }
            } else if let stored {
                context.delete(stored)
            }
        }
        marks.sort(by: Self.isBefore)
        updateUndoState()
        item.updatedAt = .now
        flush()
        refreshMarks()
    }

    /// Reading order: by page, then from its top.
    private static func isBefore(_ a: PDFMarkContent, _ b: PDFMarkContent) -> Bool {
        (Double(a.pageIndex), a.bounds.minY, a.createdAt) < (Double(b.pageIndex), b.bounds.minY, b.createdAt)
    }

    // MARK: - Selection

    private func selectionChanged() {
        let text = pdfView.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedText = (text?.isEmpty ?? true) ? nil : text
    }

    // MARK: - Search

    /// The most results kept; a common word in a long book has thousands.
    static let searchLimit = 500

    /// Finds `text` in the whole PDF, off the main actor, then shows the first result
    /// from the page being read on.
    func search(_ text: String) {
        clearSearch()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        searchTask = Task { [weak self, book] in
            let results = try? await book.search(query, limit: Self.searchLimit)
            guard let self, !Task.isCancelled else { return }
            isSearching = false
            searchResults = results ?? BookSearchResults()
            foundNothing = searchResults.hits.isEmpty
            guard !foundNothing else { return }
            showSearchResult(searchResults.hits.firstIndex { $0.page.index >= self.currentPage } ?? 0)
        }
    }

    func nextSearchResult(_ step: Int = 1) {
        let count = searchResults.hits.count
        guard count > 0 else { return }
        showSearchResult((searchIndex + step + count) % count)
    }

    func clearSearch() {
        searchTask?.cancel()
        isSearching = false
        foundNothing = false
        searchResults = BookSearchResults()
        searchIndex = 0
        highlightedPages = nil
        pdfView.highlightedSelections = nil
    }

    /// The page of the shown search result, counting from 0.
    var searchResultPage: Int? {
        searchResults.hits.indices.contains(searchIndex) ? searchResults.hits[searchIndex].page.index : nil
    }

    /// What the results leave out, if anything.
    var searchNote: String? {
        var notes: [String] = []
        if searchResults.total > searchResults.hits.count { notes.append("Showing the first \(searchResults.hits.count).") }
        switch searchResults.pagesWithoutText {
        case 0: break
        case 1: notes.append("1 page has no text and wasn't searched.")
        case let count: notes.append("\(count) pages have no text and weren't searched.")
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    func showSearchResult(_ position: Int) {
        guard searchResults.hits.indices.contains(position) else { return }
        searchIndex = position
        let hit = searchResults.hits[position]
        if let selection = selection(of: hit) { pdfView.go(to: selection) } else { go(toPage: hit.page.index) }
        currentPage = hit.page.index
        highlightResults()
    }

    private func selection(of hit: BookHit) -> PDFSelection? {
        document?.page(at: hit.page.index)?.selection(for: hit.match.range)
    }

    /// Highlights the results on the page being read and the ones beside it: finding
    /// where every result of a long book sits would hold up scrolling.
    private func highlightResults() {
        guard !searchResults.hits.isEmpty else { return }
        let pages = (currentPage - 1)...(currentPage + 1)
        guard pages != highlightedPages else { return }
        highlightedPages = pages
        pdfView.highlightedSelections = searchResults.hits.filter { pages.contains($0.page.index) }.compactMap(selection(of:))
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

    /// Registers the undo of a change just made to a page's ink.
    private func registerUndo(of step: InkStep) {
        undoManager.registerUndo(withTarget: self) { controller in
            controller.setInk(step.before, onPage: step.page, from: step.after)
        }
    }

    private func updateUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    /// Replaces a page's ink, undoably.
    private func setInk(_ drawing: PKDrawing, onPage index: Int, from previous: PKDrawing) {
        eraseStep = nil
        registerUndo(of: InkStep(page: index, before: previous, after: drawing))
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
        guard isStored else { return }
        storePostilDraft()
        do {
            try context.save()
        } catch {
            Log.persistence.error("Couldn't save a PDF: \(error)")
        }
    }

    // MARK: - Scenario hooks

    /// Debug: set the gestures up as with "Only Draw with Apple Pencil" on, a finger
    /// standing in for the Pencil, so UI tests (which can't send Pencil touches) see the
    /// same contention between circling and scrolling, and can write and erase.
    static var debugFingerIsPencil: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-fingerIsPencil")
        #else
        false
        #endif
    }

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

    /// Begins an eraser drag on a shown page, as the Pencil touching down does.
    func debugBeginErasing(onPage index: Int) -> Bool {
        guard tool == .eraser, let canvas = canvases[index], canvas.isUserInteractionEnabled,
              canvas.tool is PKEraserTool else { return false }
        canvasViewDidBeginUsingTool(canvas)
        return true
    }

    /// The eraser drag reaches a page's first stroke.
    func debugEraseStroke(onPage index: Int) {
        guard let canvas = canvases[index] else { return }
        canvas.drawing = PKDrawing(strokes: canvas.drawing.strokes.dropFirst())
    }

    /// The Apple Pencil double-tap (or squeeze), if the reader is listening for it.
    func debugPencilDoubleTap() {
        if pencilInteraction.isEnabled { switchEraser() }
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

    /// Selects from the start of one page to the end of another.
    func debugSelect(fromPage first: Int, throughPage last: Int) -> Bool {
        guard let document, let start = document.page(at: first), let end = document.page(at: last),
              let selection = document.selection(from: start, atCharacterIndex: 0,
                                                 to: end, atCharacterIndex: max(end.numberOfCharacters - 1, 0)) else { return false }
        pdfView.setCurrentSelection(selection, animate: false)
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
            canvas.drawingPolicy = Self.debugFingerIsPencil ? .anyInput : .pencilOnly
            canvas.delegate = self
            applyTool(to: canvas)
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
    /// A drag's undo step ends when the next one begins, not when it ends: PencilKit can
    /// report the last change after `canvasViewDidEndUsingTool`.
    nonisolated func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        MainActor.assumeIsolated {
            isErasing = tool == .eraser
            eraseStep = nil
        }
    }

    nonisolated func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        MainActor.assumeIsolated {
            guard !isRestoring, let index = canvases.first(where: { $0.value === canvasView })?.key else { return }
            let inverse = Self.scale(of: canvasView, page: document?.page(at: index)).inverted()
            let drawing = canvasView.drawing.transformed(using: inverse)
            let previous = ink(onPage: index)
            guard drawing != previous else { return }
            if isErasing, let eraseStep, eraseStep.page == index {
                eraseStep.after = drawing
            } else {
                let step = InkStep(page: index, before: previous, after: drawing)
                registerUndo(of: step)
                eraseStep = isErasing ? step : nil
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
        // PDFKit's own taps would otherwise win over a marker's.
        MainActor.assumeIsolated { gestureRecognizer === postilTap }
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            if gestureRecognizer === circleGesture { circleTouchDown = touch.location(in: pdfView) }
            return gestureRecognizer !== postilTap || postil(at: touch.location(in: pdfView)) != nil
        }
    }
}
