import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The app's home: your notes, and the open note's page.
///
/// A sidebar lists notes, most recently changed first; the open note fills the rest.
/// On iPhone the two collapse into a list that pushes the note. The open note is
/// remembered per window.
struct NotesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @Query(sort: \PDFItem.updatedAt, order: .reverse) private var pdfs: [PDFItem]

    @SceneStorage("NotesView.selectedNote") private var selectedNoteID: String?
    @Environment(AppNavigation.self) private var navigation: AppNavigation?
    @State private var notePendingDeletion: Note?
    @State private var pdfPendingDeletion: PDFItem?
    @State private var isImportingPDF = false
    @State private var importError: String?
    @State private var showsPDFNotes = false

    /// Notes and PDFs together, most recently changed first.
    private var items: [LibraryItem] {
        (notes.map(LibraryItem.note) + pdfs.map(LibraryItem.pdf)).sorted { $0.updatedAt > $1.updatedAt }
    }

    private var selectedPDF: PDFItem? {
        guard let id = selection.wrappedValue else { return nil }
        return pdfs.first { $0.id == id }
    }

    private var selection: Binding<UUID?> {
        Binding(
            get: { selectedNoteID.flatMap(UUID.init(uuidString:)) },
            set: { selectedNoteID = $0?.uuidString }
        )
    }

    private var selectedNote: Note? {
        guard let id = selection.wrappedValue else { return nil }
        return notes.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                ForEach(items) { item in
                    switch item {
                    case .note(let note):
                        NoteRow(note: note)
                            .tag(note.id)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    notePendingDeletion = note
                                }
                            }
                    case .pdf(let pdf):
                        PDFRow(pdf: pdf)
                            .tag(pdf.id)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    pdfPendingDeletion = pdf
                                }
                            }
                            .scenarioControl("PDF: \(pdf.displayTitle)", selected: selection.wrappedValue == pdf.id) {
                                selection.wrappedValue = pdf.id
                            }
                    }
                }
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("No Notes", systemImage: "note.text")
                    } description: {
                        Text("Write proofs and derivations with Apple Pencil; export them as PDF.")
                    } actions: {
                        Button("New Note", action: createNote)
                            .buttonStyle(.glassProminent)
                    }
                }
            }
            .navigationTitle("Notes")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Note", systemImage: "square.and.pencil", action: createNote)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Import PDF", systemImage: "doc.badge.plus") { isImportingPDF = true }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("PDF Notes", systemImage: "list.bullet.rectangle") { showsPDFNotes = true }
                        .disabled(pdfs.isEmpty)
                        .scenarioControl("All PDF Notes", enabled: !pdfs.isEmpty) { showsPDFNotes = true }
                }
            }
            .fileImporter(isPresented: $isImportingPDF, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let url): importPDF(at: url)
                case .failure(let error): importError = error.localizedDescription
                }
            }
            .alert("Couldn't Import", isPresented: Binding(get: { importError != nil },
                                                           set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .sheet(isPresented: $showsPDFNotes) {
                PDFNotesView(initialPDF: nil) { note in
                    showsPDFNotes = false
                    if let pdf = note.pdf {
                        pdf.lastPageIndex = note.pageIndex
                        selection.wrappedValue = pdf.id
                    }
                }
            }
        } detail: {
            if let pdf = selectedPDF {
                PDFReaderView(item: pdf) { deletePDF(pdf) }
                    .id(pdf.id)
            } else if let note = selectedNote {
                NoteEditorView(note: note) { delete(note) }
                    .id(note.id)
            } else {
                ContentUnavailableView {
                    Label("No Note Selected", systemImage: "note.text")
                } actions: {
                    Button("New Note", action: createNote)
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .confirmationDialog(
            "Delete \u{201C}\(notePendingDeletion?.displayTitle ?? "")\u{201D}?",
            isPresented: Binding(get: { notePendingDeletion != nil },
                                 set: { if !$0 { notePendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Note", role: .destructive) {
                if let notePendingDeletion {
                    delete(notePendingDeletion)
                }
                notePendingDeletion = nil
            }
        } message: {
            Text("This deletes the note and its handwriting. It can't be undone.")
        }
        .confirmationDialog(
            "Delete \u{201C}\(pdfPendingDeletion?.displayTitle ?? "")\u{201D}?",
            isPresented: Binding(get: { pdfPendingDeletion != nil },
                                 set: { if !$0 { pdfPendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete PDF", role: .destructive) {
                if let pdfPendingDeletion { deletePDF(pdfPendingDeletion) }
                pdfPendingDeletion = nil
            }
        } message: {
            Text("This deletes the PDF, your writing on it, and its notes. Cards made from its notes stay.")
        }
        .task {
            openRequestedNote()
            if selectedNote == nil && selectedPDF == nil {
                selection.wrappedValue = items.first?.id
            }
        }
        .onChange(of: navigation?.noteToOpen) { openRequestedNote() }
    }

    /// Opens the note asked for elsewhere (a card's Open Note), if it still exists.
    private func openRequestedNote() {
        guard let navigation, let id = navigation.noteToOpen else { return }
        navigation.noteToOpen = nil
        if notes.contains(where: { $0.id == id }) {
            selection.wrappedValue = id
        }
    }

    private var repository: NoteRepository { NoteRepository(context: modelContext) }

    private func createNote() {
        selection.wrappedValue = repository.create().id
    }

    private func importPDF(at url: URL) {
        do {
            selection.wrappedValue = try PDFStore.importFile(at: url, into: modelContext).id
        } catch {
            importError = error.localizedDescription
        }
    }

    private func deletePDF(_ pdf: PDFItem) {
        if selection.wrappedValue == pdf.id {
            selection.wrappedValue = nil
        }
        PDFStore.delete(pdf, context: modelContext)
    }

    private func delete(_ note: Note) {
        if selection.wrappedValue == note.id {
            selection.wrappedValue = nil
        }
        repository.delete(note)
    }
}

/// A row in the Notes list: a note or a PDF.
private enum LibraryItem: Identifiable {
    case note(Note)
    case pdf(PDFItem)

    var id: UUID {
        switch self {
        case .note(let note): note.id
        case .pdf(let pdf): pdf.id
        }
    }

    var updatedAt: Date {
        switch self {
        case .note(let note): note.updatedAt
        case .pdf(let pdf): pdf.updatedAt
        }
    }
}

/// A PDF's title, size, and notes.
private struct PDFRow: View {
    let pdf: PDFItem

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(pdf.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                Text([pdf.pageCount == 1 ? "1 page" : "\(pdf.pageCount) pages",
                      pdf.notes.isEmpty ? nil : (pdf.notes.count == 1 ? "1 note" : "\(pdf.notes.count) notes")]
                        .compactMap { $0 }.joined(separator: " · "))
                .lineLimit(1)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "doc.richtext")
                .foregroundStyle(.red)
        }
    }
}

/// A note's title, first line, and when it last changed.
private struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(note.displayTitle)
                .font(.headline)
                .lineLimit(1)
            HStack(spacing: 6) {
                Text(note.updatedAt, format: .relative(presentation: .named))
                if !note.summary.isEmpty {
                    Text(note.summary)
                        .lineLimit(1)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }
}
