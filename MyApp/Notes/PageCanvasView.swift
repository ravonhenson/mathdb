import SwiftUI
import MathDBCore
import PencilKit

/// The Notes page: a fixed-width sheet that grows downward as you write.
///
/// Ink is stored in page coordinates (`PageGeometry`), and the canvas zooms so the
/// page exactly fills the window's width. You can write across the full width.
/// Each detected line gets a numbered box that fits its ink. Apple Pencil draws; one finger
/// scrolls, two fingers pinch to zoom, tapping a line's box switches it between text
/// and math, and touching and holding a box drags the whole line.
///
/// As with `CanvasView`, data flows one way: the canvas publishes its strokes to
/// `drawing`. To clear, give the view a new `.id`.
struct PageCanvasView: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    /// The Apple Pencil tool: pen or eraser. There is no system tool palette.
    var tool: PageTool = .pen
    /// Undo and redo for this canvas.
    let controller: PageCanvasController
    let page: PageGeometry
    var lines: [NoteLine] = []
    /// Whether to draw the line boxes. Lines can be moved either way.
    var showsLines = true
    /// Lines drawn highlighted: the answer when studying, a card's faces in card mode.
    var highlights: [LineHighlight] = []
    /// Rectangles drawn on the paper (card mode's boxes), beneath the ink.
    var regions: [PageRegion] = []
    /// When set, the page is in box mode: a drag (finger or Pencil) draws a box instead
    /// of ink, two fingers scroll, and taps go to regions instead of lines.
    var boxTool: BoxTool? = nil
    /// Height of UI floating over the bottom of the canvas, so ink beneath it can be scrolled into view.
    var bottomInset: CGFloat = 0
    /// Called when a finger taps a line's box, with the point in page coordinates.
    var onTapLine: (NoteLine, CGPoint) -> Void = { _, _ in }
    /// Called when Apple Pencil is double-tapped (or squeezed) and the user's system
    /// setting is to switch tools.
    var onSwitchTool: () -> Void = {}
    /// Called as the page scrolls or zooms, with the visible part in page coordinates.
    var onVisibleRectChange: (CGRect) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(drawing: $drawing)
    }

    func makeUIView(context: Context) -> PageCanvas {
        let canvas = PageCanvas(page: page)
        canvas.drawing = drawing
        canvas.inkDidChange()
        canvas.delegate = context.coordinator
        canvas.tool = tool.pencilKitTool
        // mathdb is Apple Pencil only, in every build: fingers scroll and move lines, they never draw.
        canvas.drawingPolicy = .pencilOnly
        #if DEBUG
        // Touch tests on the simulator draw with a finger standing in for the Pencil.
        if ProcessInfo.processInfo.arguments.contains("-fingerIsPencil") { canvas.drawingPolicy = .anyInput }
        #endif
        controller.canvas = canvas
        return canvas
    }

    func updateUIView(_ canvas: PageCanvas, context: Context) {
        context.coordinator.drawing = $drawing
        if canvas.currentTool != tool {
            canvas.currentTool = tool
            canvas.tool = tool.pencilKitTool
        }
        canvas.lines = lines
        canvas.showsLineBoxes = showsLines
        canvas.highlights = highlights
        canvas.regions = regions
        canvas.boxTool = boxTool
        canvas.bottomInset = bottomInset
        canvas.onTapLine = onTapLine
        canvas.onSwitchTool = onSwitchTool
        canvas.onVisibleRectChange = onVisibleRectChange
        if controller.canvas !== canvas {
            controller.canvas = canvas
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>

        init(drawing: Binding<PKDrawing>) {
            self.drawing = drawing
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            drawing.wrappedValue = canvasView.drawing
            (canvasView as? PageCanvas)?.inkDidChange()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? PageCanvas)?.fitContent()
        }
    }
}

/// The tools Apple Pencil can use on the page.
enum PageTool: Equatable {
    case pen
    /// Erases whole strokes, so a line's remaining ink stays intact for recognition.
    case eraser

    var pencilKitTool: any PKTool {
        pencilKitTool(pen: PKInkingTool(.pen, color: .black, width: PKInkingTool.InkType.pen.defaultWidth))
    }

    /// The same, where the pen isn't the notes' black one (on a PDF's pages).
    func pencilKitTool(pen: PKInkingTool) -> any PKTool {
        switch self {
        case .pen: pen
        case .eraser: PKEraserTool(.vector)
        }
    }
}

/// Undo and redo for the page canvas, for toolbar buttons.
///
/// PencilKit registers each stroke and erase with the canvas's undo manager. This
/// forwards to it and tracks whether there's anything to undo or redo.
@Observable
final class PageCanvasController {
    private(set) var canUndo = false
    private(set) var canRedo = false

    @ObservationIgnored weak var canvas: PKCanvasView? {
        didSet { refresh() }
    }
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init() {
        // Undo groups close at the end of the event, after the drawing-changed callback,
        // so follow the undo manager's own notifications instead.
        let names: [Notification.Name] = [.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange,
                                          .NSUndoManagerDidRedoChange, .NSUndoManagerDidOpenUndoGroup]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func undo() {
        canvas?.undoManager?.undo()
        refresh()
    }

    func redo() {
        canvas?.undoManager?.redo()
        refresh()
    }

    /// Forgets the history, e.g. after the page is cleared and its canvas replaced.
    func removeAllActions() {
        canvas?.undoManager?.removeAllActions()
        refresh()
    }

    /// The page's undo manager, for changes made outside PencilKit (e.g. a line's kind).
    var undoManager: UndoManager? { canvas?.undoManager }

    func refresh() {
        canUndo = canvas?.undoManager?.canUndo ?? false
        canRedo = canvas?.undoManager?.canRedo ?? false
    }
}

/// A line drawn differently from the rest, found by one of its strokes (lines are
/// renumbered as the page changes; strokes aren't).
struct LineHighlight: Equatable {
    /// Index of a stroke of the line in the drawing.
    var stroke: Int
    /// The box's color; `nil` keeps the line's own.
    var tint: UIColor? = nil
    /// Shown above the box in place of the line's number.
    var title: String? = nil
    /// Added after the label, e.g. a card mark.
    var badge: String? = nil
    /// Drawn gray without its math/text color, for modes where color means something
    /// else (card mode: color is the face, so it mustn't look like a kind).
    var isNeutral = false

    /// Shown even while line boxes are hidden.
    var isProminent: Bool { (tint != nil && !isNeutral) || title != nil }
}

/// A rectangle drawn on the paper, e.g. a box picked for a card's face.
struct PageRegion: Equatable, Identifiable {
    let id: UUID
    /// In page coordinates.
    var rect: CGRect
    var tint: UIColor
    var title: String?
}

/// Box mode: what a drawn box is tinted while dragging, and where boxes and taps go.
struct BoxTool {
    var tint: UIColor
    /// A finished box, in page coordinates.
    var onDraw: (CGRect) -> Void
    /// A tap inside a region.
    var onTapRegion: (PageRegion.ID) -> Void
}

/// A `PKCanvasView` zoomed to fit a fixed page width, with paper drawn beneath the ink.
final class PageCanvas: PKCanvasView {
    let page: PageGeometry

    var lines: [NoteLine] = [] {
        didSet { if lines != oldValue { setNeedsLayout() } }
    }
    var showsLineBoxes = true {
        didSet { if showsLineBoxes != oldValue { setNeedsLayout() } }
    }
    var highlights: [LineHighlight] = [] {
        didSet { if highlights != oldValue { setNeedsLayout() } }
    }
    var regions: [PageRegion] = [] {
        didSet { if regions != oldValue { setNeedsLayout() } }
    }
    var boxTool: BoxTool? {
        didSet { if (boxTool == nil) != (oldValue == nil) { updateGestures() } }
    }
    var onTapLine: (NoteLine, CGPoint) -> Void = { _, _ in }
    var onSwitchTool: () -> Void = {}
    var onVisibleRectChange: (CGRect) -> Void = { _ in }
    /// The tool last applied from SwiftUI, so it's only set again when it changes.
    var currentTool: PageTool = .pen
    var bottomInset: CGFloat = 0 {
        didSet {
            guard bottomInset != oldValue else { return }
            contentInset.bottom = bottomInset
            verticalScrollIndicatorInsets.bottom = bottomInset
            setNeedsLayout()
        }
    }

    private let paper = PaperView()
    /// The bottom of the ink, in page coordinates; updated when the ink changes rather
    /// than measured (over every stroke) on each scroll frame.
    private var inkBottom: CGFloat = 0
    /// What the paper last drew, so scrolling (which lays out every frame) skips it.
    private var paperState: PaperView.State?
    private var lastVisibleRect = CGRect.null

    /// The line being dragged: its strokes, where the finger started (page
    /// coordinates), and the drawing before the drag.
    private var move: (strokes: [Int], start: CGPoint, original: PKDrawing)?
    private lazy var moveGesture: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handleMove(_:)))
        gesture.minimumPressDuration = 0.35
        // Fingers only; Apple Pencil always draws.
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        gesture.delegate = lineGestureDelegate
        return gesture
    }()
    private lazy var tapGesture: UITapGestureRecognizer = {
        let gesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        gesture.delegate = lineGestureDelegate
        return gesture
    }()
    /// The box being dragged out in box mode: where it started and its current rect, in page coordinates.
    private var liveBox: (start: CGPoint, rect: CGRect)?
    private lazy var boxGesture: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handleBox(_:)))
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                     NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        gesture.maximumNumberOfTouches = 1
        gesture.isEnabled = false
        return gesture
    }()
    private lazy var pencilDelegate = PencilDelegate { [unowned self] in onSwitchTool() }
    private lazy var lineGestureDelegate = LineGestureDelegate { [unowned self] gesture in
        // Only a touch on a line's box (a region's, in box mode) acts on it; anywhere else stays a scroll.
        let point = pagePoint(of: gesture)
        return boxTool != nil ? region(at: point) != nil : line(at: point) != nil
    }
    /// The zoom that makes the page exactly fill the view's width, and the width it was computed for.
    private var fit: (width: CGFloat, scale: CGFloat)?

    init(page: PageGeometry) {
        self.page = page
        super.init(frame: .zero)
        // Paper is always white, so keep PencilKit from inverting ink colors in Dark Mode.
        overrideUserInterfaceStyle = .light
        // The canvas must be transparent: PencilKit paints its background color over
        // anything placed behind the ink, which would hide the paper.
        backgroundColor = .clear
        isOpaque = false
        alwaysBounceVertical = true
        showsHorizontalScrollIndicator = false
        insertSubview(paper, at: 0)
        addGestureRecognizer(moveGesture)
        addGestureRecognizer(tapGesture)
        addGestureRecognizer(boxGesture)
        let pencilInteraction = UIPencilInteraction(delegate: pencilDelegate)
        addInteraction(pencilInteraction)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitWidth()
        fitContent()
        if subviews.first !== paper {
            sendSubviewToBack(paper)
        }
        let state = PaperView.State(size: contentSize, scale: zoomScale, lines: lines,
                                    showsBoxes: showsLineBoxes, liftedStroke: move?.strokes.first,
                                    highlights: highlights, regions: regions,
                                    liveBox: liveBox.map { PageRegion(id: PaperView.liveBoxID, rect: $0.rect,
                                                                      tint: boxTool?.tint ?? .systemBlue) })
        if state != paperState {
            paperState = state
            paper.frame = CGRect(origin: .zero, size: contentSize)
            paper.update(page: page, state: state)
            updateAccessibility(scale: zoomScale)
        }

        let scale = max(zoomScale, 0.0001)
        let visible = CGRect(x: contentOffset.x / scale, y: contentOffset.y / scale,
                             width: bounds.width / scale, height: bounds.height / scale)
        if visible != lastVisibleRect {
            lastVisibleRect = visible
            onVisibleRectChange(visible)
        }
    }

    /// Re-measures the ink after it changes, then resizes the scrollable area.
    func inkDidChange() {
        inkBottom = drawing.strokes.isEmpty ? 0 : drawing.bounds.maxY
        fitContent()
    }

    /// One VoiceOver element per line box, reading out the line's number and reading.
    private func updateAccessibility(scale: CGFloat) {
        guard UIAccessibility.isVoiceOverRunning else {
            accessibilityElements = nil
            return
        }
        accessibilityElements = lines.map { line in
            let element = UIAccessibilityElement(accessibilityContainer: self)
            let box = PaperView.box(for: line)
            element.accessibilityFrameInContainerSpace = CGRect(x: box.minX * scale, y: box.minY * scale,
                                                                width: box.width * scale, height: box.height * scale)
            element.accessibilityLabel = PaperView.accessibilityLabel(for: line)
            element.accessibilityHint = "Double-tap to switch between math and text."
            return element
        }
    }

    /// How far you can zoom out, relative to the page filling the width. Below 1 so
    /// the page's edges come into view against the gray background.
    private static let minimumZoom: CGFloat = 0.85
    private static let maximumZoom: CGFloat = 4

    /// The page opens filling the width; pinch zoom runs from slightly smaller than
    /// that up to 4×. When the width changes (rotation, Split View), zoom resets to fit.
    private func fitWidth() {
        guard bounds.width > 0, fit?.width != bounds.width else { return }
        let scale = bounds.width / page.width
        fit = (bounds.width, scale)
        minimumZoomScale = scale * Self.minimumZoom
        maximumZoomScale = scale * Self.maximumZoom
        zoomScale = scale
    }

    /// Sizes the scrollable area: the page width, and always a full screen of blank
    /// page below the lowest ink, so there's room to keep writing and to scroll.
    func fitContent() {
        let visibleHeight = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        let size = CGSize(width: page.width * zoomScale,
                          height: max(visibleHeight, inkBottom * zoomScale) + max(visibleHeight, 200))
        if contentSize != size {
            contentSize = size
        }
        // Center the page when it's narrower than the view (zoomed out).
        let side = max(0, (bounds.width - size.width) / 2)
        if contentInset.left != side || contentInset.right != side {
            contentInset.left = side
            contentInset.right = side
        }
    }

    // MARK: - Moving lines

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        tap(at: pagePoint(of: gesture))
    }

    /// A finger tap at `point` (page coordinates): acts on the line whose box it's in,
    /// or in box mode on the region it's in.
    private func tap(at point: CGPoint) {
        if let boxTool {
            guard let region = region(at: point) else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            boxTool.onTapRegion(region.id)
            return
        }
        guard let line = line(at: point) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        onTapLine(line, point)
    }

    @objc private func handleMove(_ gesture: UILongPressGestureRecognizer) {
        let point = pagePoint(of: gesture)
        switch gesture.state {
        case .began:
            guard let line = line(at: point) else { return }
            move = (line.strokeIndices, point, drawing)
            setScrollingPaused(true)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            setNeedsLayout()
        case .changed:
            guard let move else { return }
            let offset = CGAffineTransform(translationX: point.x - move.start.x, y: point.y - move.start.y)
            var moved = move.original
            for index in move.strokes {
                moved.strokes[index].transform = move.original.strokes[index].transform.concatenating(offset)
            }
            replaceDrawing(with: moved)
        case .ended:
            guard let move else { return }
            self.move = nil
            setScrollingPaused(false)
            registerUndo(from: move.original, to: drawing, actionName: "Move Line")
            setNeedsLayout()
        default:
            guard let move else { return }
            self.move = nil
            setScrollingPaused(false)
            replaceDrawing(with: move.original)
        }
    }

    /// Stops the page from scrolling or zooming under a line being dragged.
    private func setScrollingPaused(_ paused: Bool) {
        panGestureRecognizer.isEnabled = !paused
        pinchGestureRecognizer?.isEnabled = !paused
    }

    // MARK: - Box mode

    /// In box mode the Pencil and one finger draw boxes; scrolling takes two fingers.
    private func updateGestures() {
        let isBoxMode = boxTool != nil
        drawingGestureRecognizer.isEnabled = !isBoxMode
        boxGesture.isEnabled = isBoxMode
        moveGesture.isEnabled = !isBoxMode
        panGestureRecognizer.minimumNumberOfTouches = isBoxMode ? 2 : 1
        var touches = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        if isBoxMode { touches.append(NSNumber(value: UITouch.TouchType.pencil.rawValue)) }
        tapGesture.allowedTouchTypes = touches
        if !isBoxMode, liveBox != nil {
            liveBox = nil
            setNeedsLayout()
        }
    }

    @objc private func handleBox(_ gesture: UIPanGestureRecognizer) {
        let point = pagePoint(of: gesture)
        switch gesture.state {
        case .began:
            // The pan starts after some movement; start the box where the touch went down.
            let translation = gesture.translation(in: self)
            let scale = max(zoomScale, 0.0001)
            let start = CGPoint(x: point.x - translation.x / scale, y: point.y - translation.y / scale)
            liveBox = (start, Self.rect(start, point))
        case .changed:
            guard let box = liveBox else { return }
            liveBox = (box.start, Self.rect(box.start, point))
        case .ended:
            guard let box = liveBox else { return }
            liveBox = nil
            finishBox(Self.rect(box.start, point))
        default:
            liveBox = nil
        }
        setNeedsLayout()
    }

    /// Hands a drawn box on, unless it's too small to be meant.
    private func finishBox(_ rect: CGRect) {
        guard let boxTool, rect.width >= 8, rect.height >= 8 else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        boxTool.onDraw(rect)
    }

    private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// The smallest region containing `point`, so a box inside another can still be tapped.
    private func region(at point: CGPoint) -> PageRegion? {
        regions.filter { $0.rect.contains(point) }.min { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
    }

    /// The line whose box contains `point` (page coordinates).
    private func line(at point: CGPoint) -> NoteLine? {
        lines.first { PaperView.box(for: $0).contains(point) }
    }

    private func pagePoint(of gesture: UIGestureRecognizer) -> CGPoint {
        // In a scroll view, `self`'s coordinates are content coordinates.
        let point = gesture.location(in: self)
        let scale = max(zoomScale, 0.0001)
        return CGPoint(x: point.x / scale, y: point.y / scale)
    }

    /// Sets the drawing and tells the delegate, as a stroke would.
    private func replaceDrawing(with newDrawing: PKDrawing) {
        drawing = newDrawing
        inkDidChange()
        delegate?.canvasViewDrawingDidChange?(self)
    }

    /// Makes a change made outside PencilKit undoable (and redoable).
    private func registerUndo(from before: PKDrawing, to after: PKDrawing, actionName: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { canvas in
            canvas.replaceDrawing(with: before)
            canvas.registerUndo(from: after, to: before, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }
}

#if DEBUG
/// Input for scenarios (`Support/ScenarioDriver.swift`), through the same paths as touch.
extension PageCanvas {
    /// Taps the middle of the box of `lines[index]`, as a finger would.
    @discardableResult
    func debugTapLine(_ index: Int) -> Bool {
        guard lines.indices.contains(index) else { return false }
        let box = PaperView.box(for: lines[index])
        tap(at: CGPoint(x: box.midX, y: box.midY))
        return true
    }

    /// A finger tap at `point` in page coordinates.
    func debugTap(at point: CGPoint) {
        tap(at: point)
    }

    /// Changes the ink as writing or erasing would, undoably like a stroke.
    func debugReplaceDrawing(_ newDrawing: PKDrawing, actionName: String = "Write") {
        let before = drawing
        replaceDrawing(with: newDrawing)
        registerUndo(from: before, to: newDrawing, actionName: actionName)
    }

    /// The Apple Pencil double-tap (or squeeze).
    func debugPencilDoubleTap() {
        onSwitchTool()
    }

    /// Draws a box in box mode, as a drag would, from one corner to the other (page coordinates).
    func debugDrawBox(_ rect: CGRect) {
        finishBox(rect)
    }

    /// Whether the canvas is in box mode with PencilKit drawing off.
    var debugIsBoxMode: Bool { boxTool != nil && !drawingGestureRecognizer.isEnabled }
}
#endif

/// Handles Apple Pencil double-tap and squeeze. Following the user's system setting,
/// it switches between pen and eraser; actions that would open a tool palette are
/// ignored, since the page has none.
final class PencilDelegate: NSObject, UIPencilInteractionDelegate {
    let switchTool: () -> Void

    init(switchTool: @escaping () -> Void) {
        self.switchTool = switchTool
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        handle(UIPencilInteraction.preferredTapAction)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        handle(UIPencilInteraction.preferredSqueezeAction)
    }

    private func handle(_ action: UIPencilPreferredAction) {
        switch action {
        case .switchEraser, .switchPrevious:
            switchTool()
        default:
            break
        }
    }
}

/// Decides whether a finger gesture may act on a line. A separate object, so the
/// canvas never overrides its scroll view's own gesture handling.
private final class LineGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    let shouldBegin: (UIGestureRecognizer) -> Bool

    init(shouldBegin: @escaping (UIGestureRecognizer) -> Bool) {
        self.shouldBegin = shouldBegin
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        shouldBegin(gesture)
    }
}

/// Draws the page beneath the ink: a numbered box around each detected line.
///
/// Uses plain layers rather than `draw(_:)`, so a long page doesn't need one huge bitmap.
private final class PaperView: UIView {
    /// Space between a line's ink and its box, in page points.
    static let boxPadding: CGFloat = 6

    private var boxes: [CALayer] = []
    private var numbers: [CATextLayer] = []
    /// Outlines of inline math within prose lines.
    private var runOutlines: [CALayer] = []
    /// Regions (card boxes) and the box being drawn, with their titles.
    private var regionShapes: [CAShapeLayer] = []
    private var regionTitles: [CATextLayer] = []
    static let liveBoxID = UUID()

    /// A line's box in page coordinates: its ink plus padding.
    static func box(for line: NoteLine) -> CGRect {
        line.bounds.insetBy(dx: -boxPadding, dy: -boxPadding)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .white
        // A soft edge, visible against the gray background when zoomed out.
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 6
        layer.shadowOffset = .zero
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Lays out the layers for the current size. `scale` converts page points to view
    /// points. The line containing `liftedStroke` is being dragged and is highlighted.
    /// Everything the paper draws from; equal states draw the same.
    struct State: Equatable {
        var size: CGSize
        var scale: CGFloat
        var lines: [NoteLine]
        var showsBoxes: Bool
        var liftedStroke: Int?
        var highlights: [LineHighlight] = []
        var regions: [PageRegion] = []
        var liveBox: PageRegion?
    }

    func update(page: PageGeometry, state: State) {
        let (scale, lines, showsBoxes, liftedStroke) = (state.scale, state.lines, state.showsBoxes, state.liftedStroke)
        func highlight(of line: NoteLine) -> LineHighlight? {
            state.highlights.first { line.strokeIndices.contains($0.stroke) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // While boxes are hidden, still show the one being dragged.
        let visible = lines.filter { line in
            showsBoxes || liftedStroke.map(line.strokeIndices.contains) == true
                || highlight(of: line)?.isProminent == true
        }
        resize(&boxes, to: visible.count) {
            let box = CALayer()
            box.cornerRadius = 6
            return box
        }
        resize(&numbers, to: visible.count) {
            let number = CATextLayer()
            number.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
            number.fontSize = 13
            number.alignmentMode = .right
            return number
        }
        let numberSize = CGSize(width: 46, height: 17)
        for (index, line) in visible.enumerated() {
            let highlight = highlight(of: line)
            let title = highlight?.title
            let isNeutral = highlight?.isNeutral == true
            let isLifted = liftedStroke.map(line.strokeIndices.contains) == true || (highlight?.tint != nil && !isNeutral)
            let color = highlight?.tint ?? (isNeutral ? Self.neutralColor(for: line)
                                                      : isLifted ? UIColor.systemBlue : Self.color(for: line))
            let box = Self.box(for: line)
            let frame = CGRect(x: box.minX * scale, y: box.minY * scale,
                               width: box.width * scale, height: box.height * scale)
            boxes[index].frame = frame
            boxes[index].backgroundColor = color.withAlphaComponent(isLifted ? 0.18 : 0.08).cgColor
            boxes[index].borderColor = color.withAlphaComponent(isLifted ? 0.8 : 0.5).cgColor
            boxes[index].borderWidth = isLifted ? 2.5 : 1.5

            // The number sits just left of the box, or inside it at the page's left edge.
            if title != nil {
                // A title ("Answer", "Front") sits just above the box, clear of the ink.
                numbers[index].frame = CGRect(x: frame.minX + 2, y: frame.minY - numberSize.height - 3,
                                              width: 160, height: numberSize.height)
                numbers[index].alignmentMode = .left
            } else {
                let numberX = frame.minX - numberSize.width - 4
                numbers[index].frame = CGRect(origin: CGPoint(x: numberX >= 2 ? numberX : frame.minX + 4,
                                                              y: frame.minY + 2),
                                              size: numberSize)
                numbers[index].alignmentMode = numberX >= 2 ? .right : .left
            }
            let label = title ?? Self.label(for: line)
            numbers[index].string = highlight?.badge.map { "\(label) \($0)" } ?? label
            numbers[index].foregroundColor = color.cgColor
            numbers[index].contentsScale = traitCollection.displayScale
        }

        // Inline math in prose: a purple outline around each math run.
        let inlineMath: [CGRect] = visible.flatMap { line -> [CGRect] in
            guard case .recognized(let runs) = line.status, runs.count > 1,
                  highlight(of: line)?.isNeutral != true else { return [] }
            return runs.filter { $0.kind == .math }.map { $0.bounds.insetBy(dx: -3, dy: -3) }
        }
        resize(&runOutlines, to: inlineMath.count) {
            let outline = CALayer()
            outline.cornerRadius = 4
            outline.borderWidth = 1.5
            outline.borderColor = UIColor.systemPurple.withAlphaComponent(0.7).cgColor
            outline.backgroundColor = UIColor.systemPurple.withAlphaComponent(0.08).cgColor
            return outline
        }
        for (outline, rect) in zip(runOutlines, inlineMath) {
            outline.frame = CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                   width: rect.width * scale, height: rect.height * scale)
        }

        // Regions: dashed boxes, tinted, titled above; the one being drawn last.
        let regions = state.regions + (state.liveBox.map { [$0] } ?? [])
        resize(&regionShapes, to: regions.count) {
            let shape = CAShapeLayer()
            shape.lineWidth = 2
            shape.lineDashPattern = [7, 4]
            return shape
        }
        resize(&regionTitles, to: regions.count) {
            let title = CATextLayer()
            title.font = UIFont.systemFont(ofSize: 13, weight: .bold)
            title.fontSize = 13
            return title
        }
        for (index, region) in regions.enumerated() {
            let frame = CGRect(x: region.rect.minX * scale, y: region.rect.minY * scale,
                               width: region.rect.width * scale, height: region.rect.height * scale)
            let shape = regionShapes[index]
            shape.frame = frame
            shape.path = UIBezierPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerRadius: 6).cgPath
            shape.strokeColor = region.tint.withAlphaComponent(0.9).cgColor
            shape.fillColor = region.tint.withAlphaComponent(region.id == Self.liveBoxID ? 0.06 : 0.12).cgColor
            let title = regionTitles[index]
            title.string = region.title ?? ""
            title.foregroundColor = region.tint.cgColor
            title.contentsScale = traitCollection.displayScale
            title.frame = CGRect(x: frame.maxX - 60, y: frame.minY - 19, width: 58, height: 17)
            title.alignmentMode = .right
        }
    }

    /// The line's number, then ∑ for math, Aa for text, or Aa∑ for text with inline
    /// math, once that's known.
    private static func label(for line: NoteLine) -> String {
        switch line.composition {
        case .math: "\(line.id + 1) ∑"
        case .text: "\(line.id + 1) Aa"
        case .mixed: "\(line.id + 1) Aa∑"
        case nil: "\(line.id + 1)"
        }
    }

    /// Orange while reading and red if it failed. Once read, math is purple (as is
    /// inline math within prose) and prose is green.
    /// Gray, but still orange while being read so pending lines stand out.
    private static func neutralColor(for line: NoteLine) -> UIColor {
        if case .pending = line.status { return .systemOrange }
        return .systemGray
    }

    private static func color(for line: NoteLine) -> UIColor {
        switch line.status {
        case .pending: .systemOrange
        case .recognized: line.composition == .math ? .systemPurple : .systemGreen
        case .failed: .systemRed
        }
    }

    /// "Line 3, math: x^2 = 1", or the line's state if it isn't read yet.
    static func accessibilityLabel(for line: NoteLine) -> String {
        let number = "Line \(line.id + 1)"
        switch line.status {
        case .pending: return "\(number), reading"
        case .failed(let error): return "\(number), couldn't be read: \(error.message)"
        case .recognized:
            let kind = switch line.composition {
            case .math: "math"
            case .mixed: "text with math"
            default: "text"
            }
            return "\(number), \(kind): \(line.readingText ?? "")"
        }
    }

    /// Adds or removes layers so there are exactly `count`.
    private func resize<Layer: CALayer>(_ layers: inout [Layer], to count: Int, make: () -> Layer) {
        while layers.count < count {
            let newLayer = make()
            layer.addSublayer(newLayer)
            layers.append(newLayer)
        }
        while layers.count > count {
            layers.removeLast().removeFromSuperlayer()
        }
    }
}
