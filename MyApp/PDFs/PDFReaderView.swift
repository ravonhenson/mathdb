import PDFKit
import PencilKit
import SwiftData
import SwiftUI

/// One open PDF: read, select text, write on pages with Apple Pencil, and add notes tied
/// to portions of pages (a text selection or a Note Box).
struct PDFReaderView: View {
    let item: PDFItem
    let onDelete: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var controller: PDFReaderController?

    var body: some View {
        Group {
            if let controller, controller.item.id == item.id {
                if controller.document == nil {
                    ContentUnavailableView("Can't Open This PDF", systemImage: "exclamationmark.triangle",
                                           description: Text("The file is missing or damaged."))
                } else {
                    PDFReaderScreen(controller: controller, onDelete: onDelete)
                        // A new controller (the tab came back) brings its own PDFView; a
                        // representable never swaps its view, so the screen must be new too.
                        .id(ObjectIdentifier(controller))
                }
            } else {
                Color(white: 0.86).ignoresSafeArea()
            }
        }
        .task(id: item.id) {
            controller?.close()
            controller = PDFReaderController(item: item, context: modelContext)
        }
        .onDisappear { controller?.close() }
        // Opening a note from PDF Notes moves the reader to its page.
        .onChange(of: item.lastPageIndex) { _, page in
            if let controller, controller.currentPage != page { controller.go(toPage: page) }
        }
    }
}

/// What the note sheet is showing: a new portion, or an existing note.
private enum NoteSheet: Identifiable {
    case new(PDFStore.Portion)
    case existing(PDFNote)

    var id: String {
        switch self {
        case .new(let portion): "new-\(portion.pageIndex)-\(portion.rect.minX)-\(portion.rect.minY)"
        case .existing(let note): note.id.uuidString
        }
    }
}

private struct PDFReaderScreen: View {
    @Bindable var controller: PDFReaderController
    let onDelete: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var noteSheet: NoteSheet?
    @State private var showsNotes = false
    @State private var showsThumbnails = false
    @State private var searchText = ""
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @State private var isConfirmingDelete = false

    private var item: PDFItem { controller.item }

    var body: some View {
        PDFKitView(pdfView: controller.pdfView)
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .trailing) {
                if showsThumbnails {
                    PDFThumbnailsView(pdfView: controller.pdfView)
                        .frame(width: 96)
                        .background(.regularMaterial)
                        .transition(.move(edge: .trailing))
                }
            }
            .overlay(alignment: .bottom) { statusBar.padding() }
            .navigationTitle(item.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .searchable(text: $searchText, placement: .toolbar, prompt: "Search PDF")
            .onSubmit(of: .search) { controller.search(searchText) }
            .onChange(of: searchText) { if searchText.isEmpty { controller.clearSearch() } }
            .scenarioTextField("Search PDF", text: $searchText)
            .scenarioControl("Run Search") { controller.search(searchText) }
            .onAppear {
                controller.onPortion = { noteSheet = .new($0) }
                controller.onOpenNote = { id in
                    if let note = item.notes.first(where: { $0.id == id }) { noteSheet = .existing(note) }
                }
            }
            .sheet(item: $noteSheet, onDismiss: { controller.refreshMarks() }) { sheet in
                switch sheet {
                case .new(let portion):
                    PDFNoteEditor(pdf: item, portion: portion, note: nil)
                case .existing(let note):
                    PDFNoteEditor(pdf: item, portion: nil, note: note)
                }
            }
            .sheet(isPresented: $showsNotes, onDismiss: { controller.refreshMarks() }) {
                PDFNotesView(initialPDF: item.id) { note in
                    showsNotes = false
                    controller.go(toPage: note.pageIndex)
                }
            }
            .alert("Rename PDF", isPresented: $isRenaming) {
                TextField("Title", text: $draftTitle)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    item.title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    item.updatedAt = .now
                    try? modelContext.save()
                }
            }
            .confirmationDialog("Delete \u{201C}\(item.displayTitle)\u{201D}?", isPresented: $isConfirmingDelete,
                                titleVisibility: .visible) {
                Button("Delete PDF", role: .destructive, action: onDelete)
                    .scenarioControl("Confirm Delete PDF", action: onDelete)
            } message: {
                Text("This deletes the PDF, your writing on it, and its notes. Cards made from its notes stay.")
            }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            Text("Page \(controller.currentPage + 1) of \(controller.document?.pageCount ?? 0)")
                .monospacedDigit()
                .scenarioControl("Page \(controller.currentPage + 1) of \(controller.document?.pageCount ?? 0)") {}
            if !controller.searchResults.isEmpty {
                Divider().frame(height: 16)
                Button("Previous Result", systemImage: "chevron.up") { controller.nextSearchResult(-1) }
                    .labelStyle(.iconOnly)
                Text("\(controller.searchIndex + 1) of \(controller.searchResults.count)")
                    .monospacedDigit()
                    .scenarioControl("Result \(controller.searchIndex + 1) of \(controller.searchResults.count)") {}
                Button("Next Result", systemImage: "chevron.down") { controller.nextSearchResult() }
                    .labelStyle(.iconOnly)
                    .scenarioControl("Next Result") { controller.nextSearchResult() }
            }
            if controller.tool == .select, controller.selectedText != nil {
                Divider().frame(height: 16)
                Button("Add Note", systemImage: "note.text.badge.plus") { controller.addNoteFromSelection() }
                    .scenarioControl("Add Note") { controller.addNoteFromSelection() }
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Undo", systemImage: "arrow.uturn.backward") { controller.undo() }
                .disabled(!controller.canUndo)
                .scenarioControl("PDF Undo", enabled: controller.canUndo) { controller.undo() }
            Button("Redo", systemImage: "arrow.uturn.forward") { controller.redo() }
                .disabled(!controller.canRedo)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Picker("Tool", selection: $controller.tool) {
                ForEach(PDFReaderController.Tool.allCases) { tool in
                    Label(tool.title, systemImage: tool.systemImage).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .background {
                // One control per tool, for scenarios.
                ForEach(PDFReaderController.Tool.allCases) { tool in
                    Color.clear.scenarioControl("\(tool.title) Tool", selected: controller.tool == tool) {
                        controller.tool = tool
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("PDF Notes", systemImage: "list.bullet.rectangle") { showsNotes = true }
                .scenarioControl("PDF Notes") { showsNotes = true }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("PDF", systemImage: "ellipsis") {
                Toggle("Page Thumbnails", systemImage: "square.grid.2x2", isOn: $showsThumbnails.animation())
                Button("Rename", systemImage: "pencil") {
                    draftTitle = item.title
                    isRenaming = true
                }
                Divider()
                Button("Delete PDF", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            }
            .scenarioControl("Delete This PDF") { isConfirmingDelete = true }
        }
    }
}

/// Hosts the controller's `PDFView`.
private struct PDFKitView: UIViewRepresentable {
    let pdfView: PDFView
    func makeUIView(context: Context) -> PDFView { pdfView }
    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct PDFThumbnailsView: UIViewRepresentable {
    let pdfView: PDFView

    func makeUIView(context: Context) -> PDFThumbnailView {
        let view = PDFThumbnailView()
        view.pdfView = pdfView
        view.layoutMode = .vertical
        view.thumbnailSize = CGSize(width: 72, height: 96)
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PDFThumbnailView, context: Context) {}
}

// MARK: - Note editor

/// Writes a note about a portion of a PDF: a new one (from `portion`) or an existing
/// `note`. A note may be just the portion, with nothing written.
struct PDFNoteEditor: View {
    let pdf: PDFItem
    let portion: PDFStore.Portion?
    let note: PDFNote?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var ink = PKDrawing()
    @State private var showsCanvas = false
    @State private var isConfirmingDelete = false
    @State private var isWritingMath = false

    private var snapshot: Data? { note?.snapshot ?? portion?.image }
    private var quoted: String { note?.quotedText ?? portion?.text ?? "" }
    private var pageIndex: Int { note?.pageIndex ?? portion?.pageIndex ?? 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section("Page \(pageIndex + 1)") {
                    if let snapshot, let image = UIImage(data: snapshot) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 220)
                            .accessibilityLabel("Portion of the page")
                    }
                    if !quoted.isEmpty {
                        Text(quoted)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(6)
                            .textSelection(.enabled)
                    }
                }
                Section {
                    TextField("Your note (optional)", text: $text, axis: .vertical)
                        .lineLimit(2...8)
                        .scenarioTextField("PDF Note Text", text: $text)
                    if text.contains("$") {
                        CardFaceView(text: text)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Note preview")
                    }
                    Button("Write Math", systemImage: "function") { isWritingMath = true }
                        .scenarioControl("Write PDF Note Math") { isWritingMath = true }
                    if showsCanvas || !ink.strokes.isEmpty {
                        CanvasView(drawing: $ink)
                            .frame(height: 200)
                            .clipShape(.rect(cornerRadius: 10))
                    } else {
                        Button("Write by Hand", systemImage: "pencil.and.scribble") { showsCanvas = true }
                    }
                } header: {
                    Text("Note")
                } footer: {
                    Text("Write Math reads your handwriting into LaTeX; as a card's back it's the answer to check. Write by Hand keeps it as you wrote it. Or leave it empty to keep just the portion.")
                }
                if note != nil {
                    Section {
                        Button("Delete Note", role: .destructive) { isConfirmingDelete = true }
                            .scenarioControl("Delete PDF Note") { deleteNote() }
                    }
                }
            }
            .navigationTitle(note == nil ? "New Note" : "Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .scenarioControl("Cancel PDF Note") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .scenarioControl("Save PDF Note") { save() }
                }
            }
            .sheet(isPresented: $isWritingMath) {
                HandwritingLaTeXSheet(title: "Write Math", text: $text, format: { "$$\($0)$$" })
            }
            .confirmationDialog("Delete this note?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Note", role: .destructive) { deleteNote() }
            } message: {
                Text("Cards made from it stay.")
            }
        }
        .onAppear {
            text = note?.text ?? ""
            ink = note?.drawing ?? PKDrawing()
        }
    }

    private func save() {
        let target: PDFNote
        if let note {
            target = note
        } else if let portion {
            target = PDFNote(pdf: pdf, pageIndex: portion.pageIndex, rect: portion.rect, quotedText: portion.text,
                             isTextSelection: portion.isTextSelection, snapshot: portion.image)
            modelContext.insert(target)
        } else {
            return
        }
        target.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        target.ink = ink.strokes.isEmpty ? nil : ink.dataRepresentation()
        target.updatedAt = .now
        pdf.updatedAt = .now
        try? modelContext.save()
        dismiss()
    }

    private func deleteNote() {
        if let note {
            modelContext.delete(note)
            try? modelContext.save()
        }
        dismiss()
    }
}
