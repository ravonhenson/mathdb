import OSLog
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The app's home: your notes, and the open note's page.
///
/// A sidebar lists notes and PDFs, most recently changed first, grouped into folders the
/// person makes (one level; see `Folder`); the open note fills the rest.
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
    /// The list hides while a note or PDF is open, so the page gets the whole width; the
    /// sidebar button brings it back over the page.
    @State private var columns = NavigationSplitViewVisibility.automatic
    @Query(sort: \Folder.sortIndex) private var folders: [Folder]
    /// Folders (and No Folder) the person has collapsed, by id, comma-separated.
    @AppStorage("NotesView.collapsedFolders") private var collapsedRaw = ""
    @State private var folderEditor: FolderEditor?
    @State private var folderName = ""
    @State private var folderPendingDeletion: Folder?
    @State private var itemToMove: LibraryItem?
    /// The folder a PDF being imported goes into (Import PDF Here).
    @State private var importFolder: Folder?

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
        NavigationSplitView(columnVisibility: $columns) {
            library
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
                    Button("New Note") { createNote() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .navigationSplitViewStyle(.prominentDetail)
        .onChange(of: selection.wrappedValue) { _, id in
            if id != nil { withAnimation { columns = .detailOnly } }
            revealSelection()
        }
        .background {
            // Scenarios open PDFs by name whether or not the list is showing.
            ForEach(pdfs) { pdf in
                Color.clear.scenarioControl("PDF: \(pdf.displayTitle)", selected: selection.wrappedValue == pdf.id) {
                    selection.wrappedValue = pdf.id
                }
            }
            Color.clear.scenarioControl("Show Library") { columns = .all }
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
            Text("This deletes the PDF, your writing on it, its highlights and postils, and its conversations with Claude. Cards made from it stay.")
        }
        .task {
            openRequestedNote()
            if selectedNote == nil && selectedPDF == nil {
                selection.wrappedValue = items.first?.id
            }
        }
        .onChange(of: navigation?.noteToOpen) { openRequestedNote() }
        .onChange(of: navigation?.pdfToOpen) { openRequestedPDF() }
    }

    // MARK: - The list

    /// Folders, each a section that collapses, then everything not in one. With no
    /// folders yet it's the plain list, newest first.
    private var library: some View {
        List(selection: selection) {
            if folders.isEmpty {
                rows(items, in: nil)
            } else {
                ForEach(folders) { folder in
                    Section(isExpanded: expanded(folder.id.uuidString)) {
                        rows(items(in: folder), in: folder, indented: true)
                    } header: {
                        folderHeader(folder)
                    }
                }
                Section(isExpanded: expanded(Self.unfiledKey)) {
                    rows(items(in: nil), in: nil)
                } header: {
                    Text("No Folder")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .padding(.vertical, 2)
                        .scenarioControl("Folder: No Folder", selected: !collapsed.contains(Self.unfiledKey)) {
                            toggle(Self.unfiledKey)
                        }
                }
            }
        }
        .overlay {
            if items.isEmpty && folders.isEmpty {
                ContentUnavailableView {
                    Label("No Notes", systemImage: "note.text")
                } description: {
                    Text("Write proofs and derivations with Apple Pencil; export them as PDF.")
                } actions: {
                    Button("New Note") { createNote() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .navigationTitle("Notes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil") { createNote() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Import PDF", systemImage: "doc.badge.plus") { startImport(into: nil) }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("New Folder", systemImage: "folder.badge.plus") { startNewFolder() }
                    .scenarioControl("New Folder") { startNewFolder() }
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
        .alert(folderEditorTitle, isPresented: Binding(get: { folderEditor != nil },
                                                      set: { if !$0 { folderEditor = nil } })) {
            TextField("Name", text: $folderName)
            Button(folderEditor?.isRename == true ? "Rename" : "Create") { commitFolderEditor() }
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { folderEditor = nil }
        } message: {
            if folderEditor?.isRename != true { Text("For a course or topic, like Linear Algebra.") }
        }
        .sheet(item: $itemToMove) { item in
            MoveToFolderSheet(title: item.title, folders: folders, current: item.folder,
                              onPick: { move(item, to: $0) },
                              onCreate: { name in
                                  let folder = Folders.create(named: name, after: folders, in: modelContext)
                                  move(item, to: folder)
                              })
        }
        .confirmationDialog(
            "Delete \u{201C}\(folderPendingDeletion?.displayName ?? "")\u{201D}?",
            isPresented: Binding(get: { folderPendingDeletion != nil },
                                 set: { if !$0 { folderPendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Folder", role: .destructive) {
                if let folderPendingDeletion { deleteFolder(folderPendingDeletion) }
                folderPendingDeletion = nil
            }
        } message: {
            Text(folderPendingDeletion.map(Self.deletionMessage) ?? "")
        }
        .background {
            // Scenarios fill and confirm the alert and dialogs through these, as with
            // Confirm Delete PDF; tools/touch drives the real ones.
            Color.clear.scenarioTextField("Folder Name", text: $folderName)
            if folderEditor != nil {
                Color.clear.scenarioControl("Confirm Folder Name",
                                            enabled: !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    commitFolderEditor()
                }
            }
            if let folder = folderPendingDeletion {
                Color.clear.scenarioControl("Confirm Delete Folder") {
                    deleteFolder(folder)
                    folderPendingDeletion = nil
                }
            }
        }
    }

    /// The rows for `list`, with Move and Delete; an empty folder gets a hint row instead.
    private func rows(_ list: [LibraryItem], in folder: Folder?, indented: Bool = false) -> some View {
        let slots = list.isEmpty && folder != nil ? [RowSlot(item: nil)] : list.map { RowSlot(item: $0) }
        return ForEach(slots) { slot in
            if let item = slot.item {
                row(item, indented: indented)
            } else {
                Text("Hold a note and choose Move to Folder.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.leading, indented ? 16 : 0)
                    .selectionDisabled()
            }
        }
    }

    private func row(_ item: LibraryItem, indented: Bool) -> some View {
            Group {
                switch item {
                case .note(let note): NoteRow(note: note)
                case .pdf(let pdf): PDFRow(pdf: pdf)
                }
            }
            .padding(.leading, indented ? 16 : 0)
            .tag(item.id)
            .swipeActions {
                Button("Delete", systemImage: "trash", role: .destructive) { askToDelete(item) }
                Button("Move", systemImage: "folder") { itemToMove = item }
                    .tint(.indigo)
            }
            .contextMenu {
                Menu("Move to Folder", systemImage: "folder") {
                    ForEach(folders) { folder in
                        Button(folder.displayName) { move(item, to: folder) }
                            .disabled(item.folder?.id == folder.id)
                    }
                    Divider()
                    Button("No Folder") { move(item, to: nil) }
                        .disabled(item.folder == nil)
                    Button("New Folder\u{2026}", systemImage: "folder.badge.plus") { startNewFolder(moving: item) }
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { askToDelete(item) }
            }
            .scenarioControl("Move \(item.title)") { itemToMove = item }
    }

    /// A folder's name and how much is in it, with a … menu for the rest.
    private func folderHeader(_ folder: Folder) -> some View {
        let key = folder.id.uuidString
        let name = folder.displayName
        let index = folders.firstIndex { $0.id == folder.id } ?? 0
        return HStack(spacing: 10) {
            Label(name, systemImage: "folder")
                .accessibilityLabel("\(name), \(folder.itemCount == 1 ? "1 item" : "\(folder.itemCount) items")")
                .font(.headline)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(folder.itemCount)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Menu {
                folderMenu(folder, index: index)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .imageScale(.large)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(name) Options")
        }
        .contentShape(Rectangle())
        .scenarioControl("Folder: \(name)", selected: !collapsed.contains(key)) { toggle(key) }
        .scenarioControl("New Note in \(name)") { createNote(in: folder) }
        .scenarioControl("Rename Folder \(name)") { startRename(folder) }
        .scenarioControl("Move Folder \(name) Up", enabled: index > 0) { Folders.move(folder, to: index - 1, in: folders); save() }
        .scenarioControl("Delete Folder \(name)") { folderPendingDeletion = folder }
    }

    /// Everything for a folder, from its header's … button (section headers in a List
    /// get no context menu, and these shouldn't be hidden behind a hold anyway).
    @ViewBuilder private func folderMenu(_ folder: Folder, index: Int) -> some View {
        Button("New Note Here", systemImage: "square.and.pencil") { createNote(in: folder) }
        Button("Import PDF Here", systemImage: "doc.badge.plus") { startImport(into: folder) }
        Divider()
        Button("Rename\u{2026}", systemImage: "pencil") { startRename(folder) }
        Button("Move Up", systemImage: "arrow.up") { Folders.move(folder, to: index - 1, in: folders); save() }
            .disabled(index == 0)
        Button("Move Down", systemImage: "arrow.down") { Folders.move(folder, to: index + 1, in: folders); save() }
            .disabled(index == folders.count - 1)
        Divider()
        Button("Delete Folder\u{2026}", systemImage: "trash", role: .destructive) { folderPendingDeletion = folder }
    }

    // MARK: - Folders

    private static let unfiledKey = "none"

    private func items(in folder: Folder?) -> [LibraryItem] {
        items.filter { $0.folder?.id == folder?.id }
    }

    private var collapsed: Set<String> {
        Set(collapsedRaw.split(separator: ",").map(String.init))
    }

    private func expanded(_ key: String) -> Binding<Bool> {
        Binding(get: { !collapsed.contains(key) }, set: { setExpanded(key, $0) })
    }

    private func setExpanded(_ key: String, _ open: Bool) {
        var keys = collapsed
        if open { keys.remove(key) } else { keys.insert(key) }
        collapsedRaw = keys.sorted().joined(separator: ",")
    }

    private func toggle(_ key: String) {
        withAnimation { setExpanded(key, collapsed.contains(key)) }
    }

    /// Opens the folder the open item is in, so it's showing when the list comes back.
    private func revealSelection() {
        guard let id = selection.wrappedValue, let item = items.first(where: { $0.id == id }) else { return }
        setExpanded(item.folder?.id.uuidString ?? Self.unfiledKey, true)
    }

    private var folderEditorTitle: String {
        folderEditor?.isRename == true ? "Rename Folder" : "New Folder"
    }

    private func startNewFolder(moving item: LibraryItem? = nil) {
        folderName = ""
        folderEditor = .new(moving: item)
    }

    private func startRename(_ folder: Folder) {
        folderName = folder.name
        folderEditor = .rename(folder)
    }

    private func commitFolderEditor() {
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let editor = folderEditor else { return }
        switch editor {
        case .new(let item):
            let folder = Folders.create(named: name, after: folders, in: modelContext)
            if let item { item.setFolder(folder) }
            setExpanded(folder.id.uuidString, true)
        case .rename(let folder):
            Folders.rename(folder, to: name)
        }
        folderEditor = nil
        save()
    }

    private func move(_ item: LibraryItem, to folder: Folder?) {
        item.setFolder(folder)
        if let folder { setExpanded(folder.id.uuidString, true) }
        itemToMove = nil
        save()
    }

    private func deleteFolder(_ folder: Folder) {
        setExpanded(folder.id.uuidString, true)
        Folders.delete(folder, in: modelContext)
        save()
    }

    /// What deleting a folder does to what's in it, said plainly.
    private static func deletionMessage(_ folder: Folder) -> String {
        func count(_ n: Int, _ one: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(one)s" }
        let parts = [count(folder.notes.count, "note"), count(folder.pdfs.count, "PDF")].compactMap { $0 }
        guard !parts.isEmpty else { return "The folder is empty." }
        let n = folder.itemCount
        return "The \(parts.joined(separator: " and ")) in it \(n == 1 ? "moves" : "move") to No Folder. Nothing is deleted but the folder."
    }

    private func askToDelete(_ item: LibraryItem) {
        switch item {
        case .note(let note): notePendingDeletion = note
        case .pdf(let pdf): pdfPendingDeletion = pdf
        }
    }

    private func save() { repository.save() }

    /// Opens the note asked for elsewhere (a card's Open Note), if it still exists.
    private func openRequestedNote() {
        guard let navigation, let id = navigation.noteToOpen else { return }
        navigation.noteToOpen = nil
        if notes.contains(where: { $0.id == id }) {
            selection.wrappedValue = id
        }
    }

    /// Opens the PDF asked for elsewhere (a card's Show in PDF) at the card's page.
    private func openRequestedPDF() {
        guard let navigation, let source = navigation.pdfToOpen else { return }
        navigation.pdfToOpen = nil
        guard let pdf = pdfs.first(where: { $0.id == source.pdfID }) else { return }
        pdf.lastPageIndex = source.pageIndex
        selection.wrappedValue = pdf.id
    }

    private var repository: NoteRepository { NoteRepository(context: modelContext) }

    private func createNote(in folder: Folder? = nil) {
        let note = repository.create()
        if let folder {
            note.folder = folder
            setExpanded(folder.id.uuidString, true)
            save()
        }
        selection.wrappedValue = note.id
    }

    private func startImport(into folder: Folder?) {
        importFolder = folder
        isImportingPDF = true
    }

    private func importPDF(at url: URL) {
        do {
            let pdf = try PDFStore.importFile(at: url, into: modelContext)
            if let importFolder {
                pdf.folder = importFolder
                save()
            }
            importFolder = nil
            selection.wrappedValue = pdf.id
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

    var title: String {
        switch self {
        case .note(let note): note.displayTitle
        case .pdf(let pdf): pdf.displayTitle
        }
    }

    var folder: Folder? {
        switch self {
        case .note(let note): note.folder
        case .pdf(let pdf): pdf.folder
        }
    }

    func setFolder(_ folder: Folder?) {
        switch self {
        case .note(let note): note.folder = folder
        case .pdf(let pdf): pdf.folder = folder
        }
    }
}

/// The New Folder / Rename Folder alert: a new folder (maybe for an item being moved
/// into it), or an existing one being renamed.
private enum FolderEditor {
    case new(moving: LibraryItem?)
    case rename(Folder)

    var isRename: Bool {
        if case .rename = self { true } else { false }
    }
}

/// A PDF's title and size.
private struct PDFRow: View {
    let pdf: PDFItem

    /// "566 pages · 12 postils".
    private var detail: String {
        let pages = pdf.pageCount == 1 ? "1 page" : "\(pdf.pageCount) pages"
        return switch pdf.postils.count {
        case 0: pages
        case 1: "\(pages) · 1 postil"
        case let count: "\(pages) · \(count) postils"
        }
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(pdf.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                Text(detail)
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

/// Where to move a note or PDF: a folder, No Folder, or a new folder named right here
/// (as Apple Notes' Move does), so no alert has to open over a closing dialog.
private struct MoveToFolderSheet: View {
    let title: String
    let folders: [Folder]
    let current: Folder?
    let onPick: (Folder?) -> Void
    let onCreate: (String) -> Void
    @State private var isNaming = false
    @State private var newName = ""
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(folders) { folder in
                        let here = folder.id == current?.id
                        Button { onPick(folder) } label: {
                            HStack {
                                Label(folder.displayName, systemImage: "folder")
                                Spacer()
                                if here { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                        .disabled(here)
                        .scenarioControl("Move To: \(folder.displayName)", enabled: !here) { onPick(folder) }
                    }
                    Button { onPick(nil) } label: {
                        HStack {
                            Label("No Folder", systemImage: "tray")
                            Spacer()
                            if current == nil { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .disabled(current == nil)
                    .scenarioControl("Move To: No Folder", enabled: current != nil) { onPick(nil) }
                }
                Section {
                    if isNaming {
                        TextField("Folder Name", text: $newName)
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .onSubmit(create)
                            .scenarioTextField("New Folder Name", text: $newName)
                        Button("Create and Move", action: create)
                            .disabled(trimmedName.isEmpty)
                            .scenarioControl("Confirm New Folder", enabled: !trimmedName.isEmpty, action: create)
                    } else {
                        Button("New Folder", systemImage: "folder.badge.plus") { startNaming() }
                            .scenarioControl("Move To: New Folder", action: startNaming)
                    }
                }
            }
            .navigationTitle("Move \u{201C}\(title)\u{201D}")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .scenarioControl("Cancel Move") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func startNaming() {
        isNaming = true
        nameFocused = true
    }

    private func create() {
        guard !trimmedName.isEmpty else { return }
        onCreate(trimmedName)
    }
}

/// A row of a section: an item, or (in an empty folder) the hint.
private struct RowSlot: Identifiable {
    let item: LibraryItem?
    var id: String { item?.id.uuidString ?? "hint" }
}
