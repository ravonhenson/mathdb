import MathDBCore
import PencilKit
import SwiftUI

/// One note, open for writing: the handwriting layer (the page) with its LaTeX layer
/// (the tray's typeset preview), plus export to PDF or `.tex`, rename, and delete.
struct NoteEditorView: View {
    let note: Note
    /// Deletes the note; called after the user confirms.
    let onDelete: () -> Void

    /// Created per note when it opens rather than in `init`, so re-rendering the parent
    /// doesn't build throwaway models.
    @State private var model: NoteEditorModel?

    var body: some View {
        Group {
            // Only ever show the model that belongs to this note, even if SwiftUI
            // reuses this view for a different note.
            if let model, model.note.id == note.id {
                NotePageView(session: model, onDelete: {
                    model.discardPendingChanges()
                    onDelete()
                })
                .id(note.id)
            } else {
                Color(white: 0.86)
                    .ignoresSafeArea()
            }
        }
        .task(id: note.id) {
            model?.close()
            model = NoteEditorModel(note: note)
        }
        .onDisappear {
            model?.close()
        }
    }
}

private struct NotePageView: View {
    @Bindable var session: NoteEditorModel
    let onDelete: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var tool = PageTool.pen
    @State private var canvasController = PageCanvasController()
    @State private var trayHeight: CGFloat = 0
    @State private var isConfirmingClear = false
    @State private var isConfirmingDelete = false
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @State private var isExporting = false
    @State private var exportedFile: ExportedFile?
    @State private var exportError: String?
    @AppStorage(AppSettings.Key.notesShowsDetectedLines) private var showsDetectedLines = true
    /// Set while in card mode: taps pick lines for a card instead of switching their kind.
    @State private var cardMaker: NoteCardMaker?
    /// The line whose reading is being fixed, by index.
    @State private var fixingLine: FixedLine?

    /// Box mode on the canvas while card mode's Box tool is chosen.
    private var boxTool: BoxTool? {
        guard let cardMaker, cardMaker.tool == .box else { return nil }
        return BoxTool(tint: cardMaker.target == .front ? NoteCardMaker.frontColor : NoteCardMaker.backColor,
                       onDraw: { cardMaker.addBox($0, on: session) },
                       onTapRegion: { cardMaker.removeBox($0, on: session) })
    }

    var body: some View {
        // The tray floats over the page instead of sitting below it, so the page
        // keeps a constant size while the tray grows and shrinks.
        PageCanvasView(drawing: $session.drawing, tool: tool, controller: canvasController,
                       page: session.page, lines: session.lines,
                       showsLines: showsDetectedLines || cardMaker != nil,
                       highlights: cardMaker?.highlights(on: session) ?? [],
                       regions: cardMaker?.regions(on: session) ?? [],
                       boxTool: boxTool,
                       bottomInset: trayHeight,
                       onTapLine: { line, point in
                           if let cardMaker {
                               cardMaker.toggle(line, on: session)
                           } else {
                               session.toggleKind(of: line, at: point, undoManager: canvasController.undoManager)
                           }
                       },
                       onSwitchTool: {
                           // In card mode the Pencil's double-tap switches between front and back.
                           if let cardMaker { cardMaker.switchTarget() } else { tool = tool == .pen ? .eraser : .pen }
                       },
                       onVisibleRectChange: { session.visibleRect = $0 })
            // A fresh canvas per note and per clear, so no ink carries over.
            .id("\(session.note.id)-\(session.canvasID)")
            // The page is white; this shows around it when zoomed out.
            .background(Color(white: 0.86))
            .overlay(alignment: .bottom) {
                Group {
                    if let cardMaker {
                        CardTray(maker: cardMaker, page: session) { self.cardMaker = nil }
                    } else {
                        DocumentPanel(document: session.document, lines: session.lines,
                                      isRecognizing: session.isRecognizing,
                                      errorMessage: session.recognizerError,
                                      fixedLines: Set(session.lines.indices.filter { session.isCorrected(lineAt: $0) }),
                                      onFixLine: { fixingLine = FixedLine(index: $0) })
                    }
                }
                .padding([.horizontal, .bottom])
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { trayHeight = $0 }
                .onChange(of: cardMaker == nil) { _, isOff in
                    // Leaving card mode: stop reading the boxes' ink.
                    if isOff { session.readingRegions = [] }
                }
            }
            // Keyed by the model: coming back to the tab builds a new one (see
            // `NoteEditorView`), and it must be started too, or its lines are never read.
            .task(id: ObjectIdentifier(session)) {
                // Undo history belongs to the note that was open before.
                canvasController.removeAllActions()
                await session.start()
            }
            .navigationTitle(session.note.displayTitle)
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
            .confirmationDialog("Delete \u{201C}\(session.note.displayTitle)\u{201D}?",
                                isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Note", role: .destructive, action: onDelete)
            } message: {
                Text("This deletes the note and its handwriting. It can't be undone.")
            }
            .alert("Rename Note", isPresented: $isRenaming) {
                TextField("Title", text: $draftTitle)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    session.rename(to: draftTitle)
                }
            }
            .alert("Couldn't Export", isPresented: Binding(get: { exportError != nil },
                                                           set: { if !$0 { exportError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportError ?? "")
            }
            .sheet(item: $exportedFile) { file in
                ShareSheet(url: file.url)
            }
            .sheet(item: $fixingLine) { line in
                LineFixSheet(session: session, index: line.index)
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
            .scenarioControl("Undo", enabled: canvasController.canUndo) { canvasController.undo() }
            Button("Redo", systemImage: "arrow.uturn.forward") {
                canvasController.redo()
            }
            .disabled(!canvasController.canRedo)
            Toggle(isOn: Binding(get: { tool == .eraser }, set: { tool = $0 ? .eraser : .pen })) {
                Label("Eraser", systemImage: "eraser")
            }
            .toggleStyle(.button)
        }
        ToolbarItem(placement: .topBarTrailing) {
            // What new strokes are written as.
            Picker("Pen Mode", selection: $session.penMode) {
                ForEach(InkMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        ToolbarItem(placement: .topBarTrailing) {
            Toggle(isOn: Binding(get: { cardMaker != nil },
                                 set: { cardMaker = $0 ? NoteCardMaker() : nil })) {
                Label("Make Cards", systemImage: "rectangle.stack.badge.plus")
            }
            .toggleStyle(.button)
            .disabled(session.lines.isEmpty && cardMaker == nil)
            .help("Tap lines to make flashcards from them")
            .scenarioControl("Make Cards", enabled: !(session.lines.isEmpty && cardMaker == nil),
                             selected: cardMaker != nil) {
                cardMaker = cardMaker == nil ? NoteCardMaker() : nil
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Export", systemImage: "square.and.arrow.up") {
                Button("Export PDF", systemImage: "doc.richtext") {
                    exportPDF()
                }
                Button("Export LaTeX (.tex)", systemImage: "chevron.left.forwardslash.chevron.right") {
                    exportTeX()
                }
            }
            .disabled(!session.document.hasContent || isExporting)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Note", systemImage: "ellipsis") {
                Button("Rename", systemImage: "pencil") {
                    draftTitle = session.note.title
                    isRenaming = true
                }
                Toggle("Show Line Boxes", systemImage: "rectangle.dashed", isOn: $showsDetectedLines)
                Button("Read All Lines Again", systemImage: "arrow.clockwise") {
                    session.rereadAllLines()
                }
                .disabled(session.lines.isEmpty)
                Divider()
                Button("Clear Page", systemImage: "eraser", role: .destructive) {
                    isConfirmingClear = true
                }
                .disabled(session.isEmpty)
                Button("Delete Note", systemImage: "trash", role: .destructive) {
                    isConfirmingDelete = true
                }
            }
        }
    }

    private func exportPDF() {
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                let url = try await DocumentExporter.pdfFile(for: session.document,
                                                             named: session.note.displayTitle)
                exportedFile = ExportedFile(url: url)
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    private func exportTeX() {
        do {
            let url = try DocumentExporter.texFile(for: session.document, named: session.note.displayTitle)
            exportedFile = ExportedFile(url: url)
        } catch {
            exportError = error.localizedDescription
        }
    }
}

private struct FixedLine: Identifiable {
    let index: Int
    var id: Int { index }
}

private struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet, for sending an exported file to Files, AirDrop, Mail, and so on.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
