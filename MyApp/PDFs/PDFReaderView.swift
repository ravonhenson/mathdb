import PDFKit
import PencilKit
import SwiftData
import SwiftUI

/// One open PDF: read, search, write on pages with Apple Pencil, and make cards from it
/// with the composer docked at the bottom.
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
        // Show in PDF (from a card) moves the reader to the card's page.
        .onChange(of: item.lastPageIndex) { _, page in
            if let controller, controller.currentPage != page { controller.go(toPage: page) }
        }
    }
}

private struct PDFReaderScreen: View {
    @Bindable var controller: PDFReaderController
    let onDelete: () -> Void

    @Environment(\.modelContext) private var modelContext
    /// Whether the composer's page for writing a side by hand is open.
    @State private var isWriting = false
    /// That page's height; starts at about a third of the reader's.
    @State private var writeHeight: CGFloat = 0
    @State private var readerHeight: CGFloat = 800
    @State private var showsThumbnails = false
    @State private var searchText = ""
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @State private var isConfirmingDelete = false

    private var item: PDFItem { controller.item }

    var body: some View {
        PDFKitView(pdfView: controller.pdfView)
            .ignoresSafeArea(edges: .bottom)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { readerHeight = $0 }
            .overlay(alignment: .trailing) {
                if showsThumbnails {
                    PDFThumbnailsView(pdfView: controller.pdfView)
                        .frame(width: 96)
                        .background(.regularMaterial)
                        .transition(.move(edge: .trailing))
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 10) {
                    statusBar
                    if let composer = controller.composer {
                        CardComposerPanel(composer: composer, isWriting: $isWriting,
                                          writeHeight: $writeHeight, maxWriteHeight: readerHeight * 0.5,
                                          onClose: closeComposer)
                            .onAppear { if writeHeight == 0 { writeHeight = readerHeight * 0.32 } }
                            .onChange(of: composer.sources) { controller.refreshMarks() }
                            .onChange(of: composer.side) { controller.refreshMarks() }
                            .onChange(of: composer.addedCount) { controller.refreshMarks() }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding()
                .animation(.default, value: controller.composer == nil)
            }
            .navigationTitle(item.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            // The title is in the page pill instead: the toolbar's room goes to the tools.
            .toolbar(removing: .title)
            .toolbar { toolbar }
            .searchable(text: $searchText, placement: .toolbar, prompt: "Search PDF")
            .onSubmit(of: .search) { controller.search(searchText) }
            .onChange(of: searchText) { if searchText.isEmpty { controller.clearSearch() } }
            .scenarioTextField("Search PDF", text: $searchText)
            .scenarioControl("Run Search") { controller.search(searchText) }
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
                Text("This deletes the PDF and your writing on it. Cards made from it stay.")
            }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            (Text(item.displayTitle).fontWeight(.semibold) + Text("  ·  Page \(controller.currentPage + 1) of \(controller.document?.pageCount ?? 0)"))
                .monospacedDigit()
                .lineLimit(1)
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
                let side = controller.composer?.side.title ?? "Card"
                Button("Add to \(side)", systemImage: "plus.rectangle") { controller.takeSelection() }
                    .scenarioControl("Add Selection to Card") { controller.takeSelection() }
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    private func closeComposer() {
        isWriting = false
        controller.closeComposer()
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
            // In words: what the Pencil does right now.
            Picker("Pencil", selection: $controller.tool) {
                ForEach(PDFReaderController.Tool.allCases) { tool in
                    Text(tool.title).tag(tool)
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
            // On while a card is being made; off closes it.
            Toggle(isOn: Binding(get: { controller.composer != nil },
                                 set: { $0 ? controller.startCard() : closeComposer() })) {
                // Words, not an icon: the toolbar shows icons only for universal actions.
                Text("Make Cards")
            }
            .toggleStyle(.button)
            .scenarioControl("PDF Make Cards", enabled: controller.composer == nil) {
                controller.startCard()
            }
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
