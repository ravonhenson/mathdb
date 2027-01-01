import CoreGraphics

/// How a book's three views share the window: which are showing, how they're arranged, and
/// where the lines between them are.
public struct Workspace: Codable, Equatable, Sendable {
    public enum Pane: String, Codable, CaseIterable, Identifiable, Sendable {
        case book, postils, claude
        public var id: Self { self }
    }

    public enum Arrangement: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Side by side where there's the width for it, else stacked.
        case automatic
        case beside
        case stacked
        public var id: Self { self }
    }

    /// What's showing, the latest shown last. Never empty.
    public private(set) var shown: [Pane] = [.book]
    /// What was showing before full screen; nil outside it.
    private var shownBefore: [Pane]?
    public var arrangement = Arrangement.automatic
    /// The book on the right, or at the bottom.
    public var isFlipped = false
    /// How much of the window the second side gets, and how much of that side Claude gets
    /// when it shares it with the postils.
    private var besideShare = 0.46
    private var stackedShare = 0.5
    private var claudeShare = 0.5

    public init() {}

    public func shows(_ pane: Pane) -> Bool { shown.contains(pane) }

    public var isFullScreen: Bool { shownBefore != nil }

    public mutating func show(_ pane: Pane) {
        guard !shows(pane) else { return }
        shown.append(pane)
    }

    /// Hiding the only one goes back to what was there before, or to the book.
    public mutating func hide(_ pane: Pane) {
        shown.removeAll { $0 == pane }
        guard shown.isEmpty else { return }
        if isFullScreen { exitFullScreen() } else { shown = [.book] }
    }

    public mutating func toggle(_ pane: Pane) {
        if shows(pane) { hide(pane) } else { show(pane) }
    }

    /// One view alone. Others can be shown beside it without leaving full screen.
    public mutating func enterFullScreen(_ pane: Pane) {
        shownBefore = shownBefore ?? shown
        shown = [pane]
    }

    public mutating func exitFullScreen() {
        guard let shownBefore else { return }
        shown = shownBefore
        self.shownBefore = nil
    }

    /// As it's kept for next time: not in full screen.
    public var settled: Workspace {
        var workspace = self
        workspace.exitFullScreen()
        return workspace
    }

    // MARK: - Places

    /// A line between two sides, to drag.
    public struct Split: Equatable, Identifiable, Sendable {
        public enum Kind: Sendable {
            /// Between the two sides.
            case main
            /// Between the postils and Claude, on the second side.
            case side
        }
        public var id: Kind
        public var frame: CGRect
        /// Whether what it's between is left and right of it.
        public var isUpright: Bool
    }

    public struct Places: Equatable, Sendable {
        public var panes: [Pane: CGRect] = [:]
        public var splits: [Split] = []
    }

    public static let splitThickness: CGFloat = 12
    private static let leastWidth: CGFloat = 300
    private static let leastHeight: CGFloat = 220

    /// What fits: all three need room for two of them on one side.
    public func visible(in size: CGSize) -> [Pane] {
        let fits = size.width >= 600 && size.height >= 500 ? 3 : 2
        guard shown.count > fits else { return shown }
        // The book stays, with whatever was shown last.
        return [.book] + shown.filter { $0 != .book }.suffix(fits - 1)
    }

    public func isBeside(in size: CGSize) -> Bool {
        switch arrangement {
        case .automatic: size.width >= 640
        case .beside: true
        case .stacked: false
        }
    }

    /// With the keyboard up, `size` is what's left of the `full` room. The view being typed
    /// in then takes the others' place where it would otherwise get too little to type in.
    public func places(in size: CGSize, full: CGSize, typing: Pane?) -> Places {
        let order = Pane.allCases.filter(visible(in: full).contains)
        guard let typing, order.contains(typing), full.height - size.height > 100 else { return places(of: order, in: size) }
        for panes in [order, order.filter { $0 == typing || $0 == .book }] {
            let places = places(of: panes, in: size)
            if let height = places.panes[typing]?.height, height >= 260 { return places }
        }
        return isBeside(in: size) ? places(of: order.filter { $0 == typing || $0 == .book }, in: size) : places(of: [typing], in: size)
    }

    public func places(in size: CGSize) -> Places {
        places(of: Pane.allCases.filter(visible(in: size).contains), in: size)
    }

    private func places(of order: [Pane], in size: CGSize) -> Places {
        let all = CGRect(origin: .zero, size: size)
        guard order.count > 1 else { return Places(panes: order.first.map { [$0: all] } ?? [:]) }
        let beside = isBeside(in: size)
        let main = Self.split(all, upright: beside, secondShare: beside ? besideShare : stackedShare, secondFirst: isFlipped)
        var places = Places(panes: [order[0]: main.first], splits: [Split(id: .main, frame: main.line, isUpright: beside)])
        if order.count == 2 {
            places.panes[order[1]] = main.second
        } else {
            let side = Self.split(main.second, upright: !beside, secondShare: claudeShare, secondFirst: false)
            places.panes[order[1]] = side.first
            places.panes[order[2]] = side.second
            places.splits.append(Split(id: .side, frame: side.line, isUpright: !beside))
        }
        return places
    }

    /// Moves a line so its middle is at `point`, as far as both sides stay usable.
    public mutating func move(_ kind: Split.Kind, to point: CGPoint, in size: CGSize) {
        let beside = isBeside(in: size)
        switch kind {
        case .main:
            let length = beside ? size.width : size.height
            guard length > 0 else { return }
            let before = (beside ? point.x : point.y) / length
            let share = Self.clamped(isFlipped ? before : 1 - before, length: length, upright: beside)
            if beside { besideShare = share } else { stackedShare = share }
        case .side:
            guard let postils = places(in: size).panes[.postils], let claude = places(in: size).panes[.claude] else { return }
            let side = postils.union(claude)
            let length = beside ? side.height : side.width
            guard length > 0 else { return }
            let before = (beside ? point.y - side.minY : point.x - side.minX) / length
            claudeShare = Self.clamped(1 - before, length: length, upright: !beside)
        }
    }

    /// Both sides of a line the same size.
    public mutating func even(_ kind: Split.Kind, in size: CGSize) {
        switch kind {
        case .main: if isBeside(in: size) { besideShare = 0.5 } else { stackedShare = 0.5 }
        case .side: claudeShare = 0.5
        }
    }

    /// Keeps both sides at least the least length, or even where there isn't room for that.
    private static func clamped(_ share: Double, length: CGFloat, upright: Bool) -> Double {
        let least = Double(((upright ? leastWidth : leastHeight) + splitThickness / 2) / length)
        return least >= 0.5 ? 0.5 : min(max(share, least), 1 - least)
    }

    private static func split(_ rect: CGRect, upright: Bool, secondShare: Double,
                              secondFirst: Bool) -> (first: CGRect, line: CGRect, second: CGRect) {
        let length = upright ? rect.width : rect.height
        let share = clamped(secondShare, length: length, upright: upright)
        let edge: CGRectEdge = upright ? .minXEdge : .minYEdge
        let middle = (length * (secondFirst ? share : 1 - share)).rounded()
        let (before, rest) = rect.divided(atDistance: max(middle - splitThickness / 2, 0), from: edge)
        let (line, after) = rest.divided(atDistance: splitThickness, from: edge)
        return secondFirst ? (after, line, before) : (before, line, after)
    }
}
