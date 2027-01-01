import MathDBCore
import SwiftUI

/// The open book's arrangement (`Workspace`), kept as it was last left.
@Observable
final class WorkspaceModel {
    var layout: Workspace {
        didSet {
            guard layout.settled != oldValue.settled, !Self.isTesting else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(layout.settled), forKey: Self.key)
        }
    }
    /// The view with the keyboard, so it keeps enough room while that's up.
    var typing: Workspace.Pane?
    /// The room there is without a keyboard.
    var size = CGSize(width: 800, height: 800)

    private static let key = "PDFReader.workspace"
    /// Scenarios and touch tests start from the book alone, whatever was left before.
    private static let isTesting = ProcessInfo.processInfo.arguments.contains("-uiScenario")

    init() {
        let kept = Self.isTesting ? nil : UserDefaults.standard.data(forKey: Self.key)
        layout = kept.flatMap { try? JSONDecoder().decode(Workspace.self, from: $0) } ?? Workspace()
    }

    var visible: [Workspace.Pane] { layout.visible(in: size) }
    func isVisible(_ pane: Workspace.Pane) -> Bool { visible.contains(pane) }

    /// The bar with the book's tools goes too when full screen leaves the book out.
    var hidesToolbar: Bool { layout.isFullScreen && !isVisible(.book) }

    func change(_ change: (inout Workspace) -> Void) {
        withAnimation(.snappy(duration: 0.25)) { change(&layout) }
    }
}

extension Workspace.Pane {
    var title: String {
        switch self {
        case .book: "Book"
        case .postils: "Postils"
        case .claude: "Claude"
        }
    }

    var systemImage: String {
        switch self {
        case .book: "book"
        case .postils: "note.text"
        case .claude: "bubble.left.and.text.bubble.right"
        }
    }
}

extension Workspace.Arrangement {
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .beside: "Side by Side"
        case .stacked: "Stacked"
        }
    }

    var systemImage: String {
        switch self {
        case .automatic: "sparkles.rectangle.stack"
        case .beside: "rectangle.split.2x1"
        case .stacked: "rectangle.split.1x2"
        }
    }
}

/// Lays the views out with lines to drag between them. The book stays in place, unseen,
/// when it isn't showing, so it doesn't lose its page.
struct WorkspaceView<Content: View>: View {
    let workspace: WorkspaceModel
    @ViewBuilder let content: (Workspace.Pane) -> Content

    /// The room above the keyboard.
    @State private var available = CGSize.zero

    var body: some View {
        GeometryReader { geometry in
            let full = geometry.size
            let places = workspace.layout.places(in: CGSize(width: full.width, height: min(available.height > 0 ? available.height : full.height, full.height)),
                                                 full: full, typing: workspace.typing)
            ZStack(alignment: .topLeading) {
                ForEach(Workspace.Pane.allCases) { pane in
                    let frame = places.panes[pane]
                    if pane == .book || frame != nil {
                        let place = frame ?? CGRect(origin: .zero, size: full)
                        content(pane)
                            .frame(width: place.width, height: place.height)
                            .offset(x: place.minX, y: place.minY)
                            .opacity(frame == nil ? 0 : 1)
                            .allowsHitTesting(frame != nil)
                            .accessibilityHidden(frame == nil)
                            .zIndex(pane == .book ? 0 : 1)
                            .transition(.opacity)
                    }
                }
                ForEach(places.splits) { split in
                    SplitHandle(split: split, workspace: workspace, size: full)
                        .frame(width: split.frame.width, height: split.frame.height)
                        .offset(x: split.frame.minX, y: split.frame.minY)
                        // Where the two meet, by the main one's grip, that one is dragged.
                        .zIndex(split.id == .main ? 3 : 2)
                }
            }
            .frame(width: full.width, height: full.height, alignment: .topLeading)
            .coordinateSpace(.named(SplitHandle.space))
            .onChange(of: full, initial: true) { workspace.size = full }
        }
        .ignoresSafeArea(.keyboard)
        // The system keeps the hidden tabs' row free; without a toolbar that's taken too,
        // but for the strip with the window's own controls.
        .padding(.top, workspace.hidesToolbar ? 24 : 0)
        .ignoresSafeArea(.container, edges: workspace.hidesToolbar ? .top : [])
        .background {
            Color.clear
                .onGeometryChange(for: CGSize.self) { $0.size } action: { available = $0 }
                .padding(.top, workspace.hidesToolbar ? 24 : 0)
                .ignoresSafeArea(.container, edges: workspace.hidesToolbar ? .top : [])
        }
    }
}

/// The bar between two views: drag it to resize them, tap twice to even them out.
private struct SplitHandle: View {
    static let space = "workspace"
    let split: Workspace.Split
    let workspace: WorkspaceModel
    let size: CGSize

    private func move(by step: CGFloat) {
        workspace.layout.move(split.id, to: CGPoint(x: split.frame.midX + step, y: split.frame.midY + step), in: size)
    }

    var body: some View {
        Color.clear
            // Down to the screen's edge, as the views beside it go.
            .background(Color(.secondarySystemBackground), ignoresSafeAreaEdges: .bottom)
            .overlay {
                Capsule()
                    .fill(Color(.systemGray2))
                    .frame(width: split.isUpright ? 5 : 44, height: split.isUpright ? 44 : 5)
            }
            .contentShape(.rect.inset(by: -8))
            .hoverEffect()
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
                .onChanged { workspace.layout.move(split.id, to: $0.location, in: size) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { workspace.change { $0.even(split.id, in: size) } })
            .accessibilityElement()
            .accessibilityLabel(split.id == .main ? "Resize Panel" : "Resize Postils and Claude")
            .accessibilityAdjustableAction { move(by: $0 == .increment ? 40 : -40) }
            .accessibilityAction(named: "Same Size") { workspace.change { $0.even(split.id, in: size) } }
    }
}

/// Which views show, how they're arranged, and full screen.
struct LayoutMenu: View {
    let workspace: WorkspaceModel

    var body: some View {
        Menu("Layout", systemImage: workspace.layout.isBeside(in: workspace.size) ? "rectangle.split.2x1" : "rectangle.split.1x2") {
            Section("Show") {
                ForEach(Workspace.Pane.allCases) { pane in
                    Toggle(pane.title, systemImage: pane.systemImage, isOn: Binding(
                        get: { workspace.isVisible(pane) }, set: { isOn in workspace.change { if isOn { $0.hide(pane); $0.show(pane) } else { $0.hide(pane) } } }))
                        .disabled(workspace.visible == [pane])
                }
            }
            Section("Arrange") {
                Picker("Arrange", selection: Binding(get: { workspace.layout.arrangement }, set: { new in workspace.change { $0.arrangement = new } })) {
                    ForEach(Workspace.Arrangement.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Button("Swap Sides", systemImage: "arrow.left.arrow.right") { workspace.change { $0.isFlipped.toggle() } }
                    .disabled(workspace.visible.count < 2)
            }
            Section("Full Screen") {
                ForEach(Workspace.Pane.allCases) { pane in
                    Button(pane.title, systemImage: pane.systemImage) { workspace.change { $0.enterFullScreen(pane) } }
                        .disabled(workspace.layout.isFullScreen && workspace.visible == [pane])
                }
                if workspace.layout.isFullScreen {
                    Button("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") { workspace.change { $0.exitFullScreen() } }
                }
            }
        }
        .background {
            // Scenarios press these; menus can't be pressed until they're open.
            ForEach(Workspace.Arrangement.allCases) { arrangement in
                Color.clear.scenarioControl("Arrange \(arrangement.title)", selected: workspace.layout.arrangement == arrangement) {
                    workspace.layout.arrangement = arrangement
                }
            }
            Color.clear.scenarioControl("Swap Sides") { workspace.layout.isFlipped.toggle() }
        }
    }
}

/// Into full screen, or out of it.
struct FullScreenButton: View {
    let workspace: WorkspaceModel
    let pane: Workspace.Pane

    private func press() { workspace.change { $0.isFullScreen ? $0.exitFullScreen() : $0.enterFullScreen(pane) } }

    var body: some View {
        let isFull = workspace.layout.isFullScreen
        Button(isFull ? "Exit Full Screen" : "\(pane.title) Full Screen",
               systemImage: isFull ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", action: press)
            .scenarioControl(isFull ? "Exit Full Screen (\(pane.title))" : "\(pane.title) Full Screen", action: press)
    }
}

/// The end of the bar on the postils and the conversation. In full screen it has the
/// layout menu and Undo too, since the book's toolbar is gone.
struct PaneButtons: View {
    let workspace: WorkspaceModel
    let pane: Workspace.Pane
    let controller: PDFReaderController

    private func close() { workspace.change { $0.hide(pane) } }

    var body: some View {
        if workspace.hidesToolbar {
            // On the first of them only.
            if workspace.visible.count == 1 || pane == .postils {
                if controller.canUndo {
                    Button("Undo Change", systemImage: "arrow.uturn.backward") { controller.undo() }
                }
                LayoutMenu(workspace: workspace)
            }
        }
        FullScreenButton(workspace: workspace, pane: pane)
        // Alone in full screen, leaving that is the way out.
        if !(workspace.layout.isFullScreen && workspace.visible.count == 1) {
            Button("Close", systemImage: "xmark", action: close).scenarioControl("Close \(pane.title)", action: close)
        }
    }
}
