import SwiftUI
import PencilKit

/// The app's home: a page you write math on with Apple Pencil, turned into a LaTeX
/// document as you go. A finger scrolls, or touches and holds a line's box to move it.
struct NotesView: View {
    @Bindable var session: NoteSession

    @Environment(\.scenePhase) private var scenePhase
    @State private var toolPicker = PKToolPicker()
    @State private var canvasController = PageCanvasController()
    @State private var trayHeight: CGFloat = 0
    @State private var isConfirmingClear = false
    @AppStorage(AppSettings.Key.notesShowsDetectedLines) private var showsDetectedLines = true

    var body: some View {
        NavigationStack {
            // The tray floats over the page instead of sitting below it, so the page
            // keeps a constant size while the tray grows and shrinks.
            PageCanvasView(drawing: $session.drawing, toolPicker: toolPicker, controller: canvasController,
                           page: session.page, lines: session.lines,
                           showsLines: showsDetectedLines, bottomInset: trayHeight)
                .id(session.canvasID)
                // The page is white; this shows around it when zoomed out.
                .background(Color(white: 0.86))
                .overlay(alignment: .bottom) {
                    DocumentPanel(document: session.document, lines: session.lines,
                                  isRecognizing: session.isRecognizing,
                                  errorMessage: session.recognizerError)
                        .padding([.horizontal, .bottom])
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { trayHeight = $0 }
                }
                .task {
                    await session.start()
                }
                .navigationTitle("Notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .confirmationDialog("Clear this page?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                    Button("Clear Page", role: .destructive) {
                        session.clear()
                        // The old canvas is gone, so its undo history no longer applies.
                        canvasController.removeAllActions()
                    }
                } message: {
                    Text("This erases all handwriting on the page. It can't be undone.")
                }
        }
        .onChange(of: scenePhase) { _, phase in
            // Save immediately when leaving the foreground; the app may be closed next.
            if phase != .active {
                session.saveNow()
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Undo", systemImage: "arrow.uturn.backward") {
                canvasController.undo()
            }
            .disabled(!canvasController.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") {
                canvasController.redo()
            }
            .disabled(!canvasController.canRedo)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Page", systemImage: "doc.plaintext") {
                Toggle("Show Line Boxes", systemImage: "rectangle.dashed", isOn: $showsDetectedLines)
                Divider()
                Button("Read All Lines Again", systemImage: "arrow.clockwise") {
                    session.rereadAllLines()
                }
                .disabled(session.lines.isEmpty)
            }
            Button("Clear Page", systemImage: "trash", role: .destructive) {
                isConfirmingClear = true
            }
            .disabled(session.isEmpty)
        }
    }
}
