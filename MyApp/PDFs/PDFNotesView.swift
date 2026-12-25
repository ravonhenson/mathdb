import PencilKit
import SwiftData
import SwiftUI

/// Every note made on PDFs, in one place: filter by PDF, open one where it was made,
/// select several, and make cards from them.
struct PDFNotesView: View {
    /// The PDF to show first; `nil` shows all.
    let initialPDF: UUID?
    /// Opens a note's portion in its PDF.
    let onOpen: (PDFNote) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PDFNote.createdAt) private var allNotes: [PDFNote]
    @Query(sort: \PDFItem.title) private var pdfs: [PDFItem]
    @State private var filterPDF: UUID?
    @State private var withoutCardsOnly = false
    @State private var selection = Set<UUID>()
    @State private var editMode = EditMode.inactive
    @State private var isMakingCards = false

    init(initialPDF: UUID?, onOpen: @escaping (PDFNote) -> Void) {
        self.initialPDF = initialPDF
        self.onOpen = onOpen
        _filterPDF = State(initialValue: initialPDF)
    }

    /// Shown notes: by PDF title, then page, then top to bottom.
    private var notes: [PDFNote] {
        allNotes
            .filter { filterPDF == nil || $0.pdf?.id == filterPDF }
            .filter { !withoutCardsOnly || $0.cardID == nil }
            .sorted { a, b in
                let titles = (a.pdf?.displayTitle ?? "", b.pdf?.displayTitle ?? "")
                if titles.0 != titles.1 { return titles.0 < titles.1 }
                if a.pageIndex != b.pageIndex { return a.pageIndex < b.pageIndex }
                return a.y < b.y
            }
    }

    private var selectedNotes: [PDFNote] { notes.filter { selection.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                Section {
                    Picker("PDF", selection: $filterPDF) {
                        Text("All PDFs").tag(UUID?.none)
                        ForEach(pdfs) { pdf in
                            Text(pdf.displayTitle).tag(Optional(pdf.id))
                        }
                    }
                    .scenarioControl("Filter: All PDFs", selected: filterPDF == nil) { filterPDF = nil }
                    .background {
                        ForEach(pdfs) { pdf in
                            Color.clear.scenarioControl("Filter: \(pdf.displayTitle)", selected: filterPDF == pdf.id) {
                                filterPDF = pdf.id
                            }
                        }
                    }
                    Toggle("Without Cards Only", isOn: $withoutCardsOnly)
                        .scenarioControl("Without Cards Only", selected: withoutCardsOnly) { withoutCardsOnly.toggle() }
                }
                .selectionDisabled()

                Section {
                    ForEach(notes) { note in
                        PDFNoteRow(note: note, showsPDF: filterPDF == nil)
                            .tag(note.id)
                            .contentShape(.rect)
                            .onTapGesture {
                                if editMode.isEditing { toggle(note) } else { onOpen(note) }
                            }
                            .scenarioControl("PDF Note: \(note.text.isEmpty ? note.quotedText.prefix(20) : note.text.prefix(20))",
                                             selected: selection.contains(note.id)) {
                                if editMode.isEditing { toggle(note) } else { onOpen(note) }
                            }
                    }
                    .onDelete { offsets in
                        for index in offsets { modelContext.delete(notes[index]) }
                        try? modelContext.save()
                    }
                } header: {
                    Text(notes.count == 1 ? "1 note" : "\(notes.count) notes")
                        .scenarioControl("Shown: \(notes.count)") {}
                }
            }
            .environment(\.editMode, $editMode)
            .overlay {
                if notes.isEmpty {
                    ContentUnavailableView("No PDF Notes", systemImage: "note.text",
                                           description: Text("In a PDF, select text or use Note Box to add a note about part of a page."))
                }
            }
            .navigationTitle("PDF Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editMode.isEditing ? "Cancel" : "Select") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        selection.removeAll()
                    }
                    .scenarioControl("Select Notes", selected: editMode.isEditing) {
                        editMode = editMode.isEditing ? .inactive : .active
                        selection.removeAll()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    if editMode.isEditing {
                        Button("Make \(selection.count == 1 ? "Card" : "\(selection.count) Cards")",
                               systemImage: "rectangle.stack.badge.plus") { isMakingCards = true }
                            .disabled(selection.isEmpty)
                            .scenarioControl("Make Cards from Notes", enabled: !selection.isEmpty) { isMakingCards = true }
                    }
                }
            }
            .sheet(isPresented: $isMakingCards) {
                MakeCardsSheet(notes: selectedNotes) {
                    selection.removeAll()
                    editMode = .inactive
                }
            }
        }
    }

    private func toggle(_ note: PDFNote) {
        if selection.contains(note.id) { selection.remove(note.id) } else { selection.insert(note.id) }
    }
}

/// A note: the portion as printed, what was written, and where it's from.
private struct PDFNoteRow: View {
    let note: PDFNote
    let showsPDF: Bool

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let data = note.snapshot, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Color.secondary.opacity(0.1)
                }
            }
            .frame(width: 140, height: 80)
            .background(.white)
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))

            VStack(alignment: .leading, spacing: 4) {
                if !note.text.isEmpty {
                    Text(note.text).lineLimit(3)
                }
                if let drawing = note.drawing, !drawing.strokes.isEmpty,
                   let data = Optional(drawing.dataRepresentation()),
                   let image = CardFaceView.image(of: data, scale: displayScale) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 50, alignment: .leading)
                }
                if !note.hasWriting {
                    Text(note.quotedText.isEmpty ? "Portion only" : note.quotedText)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    if showsPDF, let pdf = note.pdf {
                        Text(pdf.displayTitle)
                    }
                    Text("Page \(note.pageIndex + 1)")
                    if note.cardID != nil {
                        Label("Card", systemImage: "rectangle.stack.fill")
                            .foregroundStyle(.blue)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Chooses the set and which side the portion goes on, then makes the cards.
private struct MakeCardsSheet: View {
    let notes: [PDFNote]
    let onMade: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ProblemSet.title) private var sets: [ProblemSet]
    @AppStorage("cards.lastSetID") private var lastSetID = ""
    @State private var setID: UUID?
    @State private var portionOnFront = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Set", selection: $setID) {
                        Text("New Set").tag(UUID?.none)
                        ForEach(sets) { set in
                            Text(set.title).tag(Optional(set.id))
                        }
                    }
                    Picker("Front", selection: $portionOnFront) {
                        Text("Page Portion").tag(true)
                        Text("Your Note").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .scenarioControl("Note on Front", selected: !portionOnFront) { portionOnFront.toggle() }
                } footer: {
                    Text(portionOnFront
                         ? "Front: the part of the page. Back: what you wrote."
                         : "Front: what you wrote. Back: the part of the page.")
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle(notes.count == 1 ? "Make 1 Card" : "Make \(notes.count) Cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make Cards") { make() }
                        .scenarioControl("Confirm Make Cards") { make() }
                }
            }
        }
        .onAppear {
            setID = UUID(uuidString: lastSetID).flatMap { id in sets.contains { $0.id == id } ? id : nil }
        }
    }

    private func make() {
        let set: ProblemSet
        if let setID, let chosen = sets.first(where: { $0.id == setID }) {
            set = chosen
        } else {
            set = ProblemSet(title: notes.first?.pdf?.displayTitle ?? "PDF Notes")
            modelContext.insert(set)
        }
        do {
            try PDFStore.makeCards(from: notes, in: set, swapped: !portionOnFront, context: modelContext)
            lastSetID = set.id.uuidString
            onMade()
            dismiss()
        } catch {
            self.error = "Couldn't make the cards: \(error.localizedDescription)"
        }
    }
}
