import SwiftUI
import PencilKit

/// The Notes page: a fixed-width sheet that grows downward as you write.
///
/// Ink is stored in page coordinates (`PageGeometry`), and the canvas zooms so the
/// page exactly fills the window's width. You can write across the full width.
/// Each detected line gets a numbered box that fits its ink. Apple Pencil draws; one finger
/// scrolls, two fingers pinch to zoom, and touching and holding a line's box drags
/// the whole line.
///
/// As with `CanvasView`, data flows one way: the canvas publishes its strokes to
/// `drawing`. To clear, give the view a new `.id`.
struct PageCanvasView: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    /// Shared across canvases so the selected tool survives a clear.
    let toolPicker: PKToolPicker
    /// Undo and redo for this canvas.
    let controller: PageCanvasController
    let page: PageGeometry
    var lines: [NoteLine] = []
    /// Whether to draw the line boxes. Lines can be moved either way.
    var showsLines = true
    /// Height of UI floating over the bottom of the canvas, so ink beneath it can be scrolled into view.
    var bottomInset: CGFloat = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(drawing: $drawing, toolPicker: toolPicker)
    }

    func makeUIView(context: Context) -> PageCanvas {
        let canvas = PageCanvas(page: page)
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.tool = PKInkingTool(.pen, color: .black, width: PKInkingTool.InkType.pen.defaultWidth)

        // mathdb is Apple Pencil only, in every build: fingers scroll and move lines, they never draw.
        canvas.drawingPolicy = .pencilOnly

        toolPicker.addObserver(canvas)
        canvas.pencilKitResponderState.activeToolPicker = toolPicker
        canvas.pencilKitResponderState.toolPickerVisibility = .visible
        controller.canvas = canvas
        return canvas
    }

    func updateUIView(_ canvas: PageCanvas, context: Context) {
        context.coordinator.drawing = $drawing
        canvas.lines = lines
        canvas.showsLineBoxes = showsLines
        canvas.bottomInset = bottomInset
        if controller.canvas !== canvas {
            controller.canvas = canvas
        }
    }

    static func dismantleUIView(_ canvas: PageCanvas, coordinator: Coordinator) {
        coordinator.toolPicker.removeObserver(canvas)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        let toolPicker: PKToolPicker

        init(drawing: Binding<PKDrawing>, toolPicker: PKToolPicker) {
            self.drawing = drawing
            self.toolPicker = toolPicker
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            drawing.wrappedValue = canvasView.drawing
            (canvasView as? PageCanvas)?.fitContent()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? PageCanvas)?.fitContent()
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

    func refresh() {
        canUndo = canvas?.undoManager?.canUndo ?? false
        canRedo = canvas?.undoManager?.canRedo ?? false
    }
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
    var bottomInset: CGFloat = 0 {
        didSet {
            guard bottomInset != oldValue else { return }
            contentInset.bottom = bottomInset
            verticalScrollIndicatorInsets.bottom = bottomInset
            setNeedsLayout()
        }
    }

    private let paper = PaperView()

    /// The line being dragged: its strokes, where the finger started (page
    /// coordinates), and the drawing before the drag.
    private var move: (strokes: [Int], start: CGPoint, original: PKDrawing)?
    private lazy var moveGesture: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handleMove(_:)))
        gesture.minimumPressDuration = 0.35
        // Fingers only; Apple Pencil always draws.
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        gesture.delegate = moveGestureDelegate
        return gesture
    }()
    private lazy var moveGestureDelegate = MoveGestureDelegate { [unowned self] gesture in
        // Only a press on a line's box picks the line up; anywhere else stays a scroll.
        line(at: pagePoint(of: gesture)) != nil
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
        paper.frame = CGRect(origin: .zero, size: contentSize)
        paper.update(page: page, scale: zoomScale, lines: lines, showsBoxes: showsLineBoxes,
                     liftedStroke: move?.strokes.first)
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
        let inkBottom = drawing.strokes.isEmpty ? 0 : drawing.bounds.maxY * zoomScale
        let size = CGSize(width: page.width * zoomScale,
                          height: max(visibleHeight, inkBottom) + max(visibleHeight, 200))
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

/// Decides whether a finger press may pick up a line. A separate object, so the
/// canvas never overrides its scroll view's own gesture handling.
private final class MoveGestureDelegate: NSObject, UIGestureRecognizerDelegate {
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
    func update(page: PageGeometry, scale: CGFloat, lines: [NoteLine], showsBoxes: Bool, liftedStroke: Int?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // While boxes are hidden, still show the one being dragged.
        let visible = lines.filter { line in
            showsBoxes || liftedStroke.map(line.strokeIndices.contains) == true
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
        let numberSize = CGSize(width: 28, height: 17)
        for (index, line) in visible.enumerated() {
            let isLifted = liftedStroke.map(line.strokeIndices.contains) == true
            let color = isLifted ? UIColor.systemBlue : Self.color(for: line.status)
            let box = Self.box(for: line)
            let frame = CGRect(x: box.minX * scale, y: box.minY * scale,
                               width: box.width * scale, height: box.height * scale)
            boxes[index].frame = frame
            boxes[index].backgroundColor = color.withAlphaComponent(isLifted ? 0.18 : 0.08).cgColor
            boxes[index].borderColor = color.withAlphaComponent(isLifted ? 0.8 : 0.5).cgColor
            boxes[index].borderWidth = isLifted ? 2.5 : 1.5

            // The number sits just left of the box, or inside it at the page's left edge.
            let numberX = frame.minX - numberSize.width - 4
            numbers[index].frame = CGRect(origin: CGPoint(x: numberX >= 2 ? numberX : frame.minX + 4,
                                                          y: frame.minY + 2),
                                          size: numberSize)
            numbers[index].alignmentMode = numberX >= 2 ? .right : .left
            numbers[index].string = "\(line.id + 1)"
            numbers[index].foregroundColor = color.cgColor
            numbers[index].contentsScale = traitCollection.displayScale
        }
    }

    private static func color(for status: NoteLine.Status) -> UIColor {
        switch status {
        case .pending: .systemOrange
        case .recognized: .systemGreen
        case .failed: .systemRed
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
