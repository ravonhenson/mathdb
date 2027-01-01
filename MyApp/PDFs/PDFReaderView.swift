import MathDBCore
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
    @State private var bookWidth: CGFloat = 800
    @State private var workspace = WorkspaceModel()
    @Environment(AppNavigation.self) private var navigation: AppNavigation?
    /// The postils weren't showing until one was opened: Done hides them again.
    @State private var showsPostilsForOne = false
    @State private var showsThumbnails = false
    @State private var showsMarks = false
    @State private var showsContents = false
    @State private var showsResults = false
    @State private var searchText = ""
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @State private var isConfirmingDelete = false

    private var item: PDFItem { controller.item }

    var body: some View {
        WorkspaceView(workspace: workspace) { pane in
            switch pane {
            case .book: pages
            case .postils: PostilsPanel(controller: controller, workspace: workspace, onDone: finishPostil)
            case .claude: ChatPanel(chat: controller.chat, controller: controller, workspace: workspace)
            }
        }
            .onChange(of: workspace.visible, initial: true) { _, visible in
                controller.isBookHidden = !visible.contains(.book)
                // Out of sight, the open postil is kept and closed.
                if !visible.contains(.postils) { controller.finishPostil() }
            }
            .toolbar(workspace.hidesToolbar ? .hidden : .automatic, for: .navigationBar)
            .onChange(of: workspace.layout.isFullScreen, initial: true) { _, isFull in navigation?.isFullScreen = isFull }
            .onDisappear { navigation?.isFullScreen = false }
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
            .onChange(of: controller.chat.part) { _, part in
                controller.refreshMarks()
                if part != nil { show(.claude) }
            }
            .onChange(of: controller.postilEditor?.id) { old, new in
                guard new != nil else { return }
                if old == nil { showsPostilsForOne = !workspace.isVisible(.postils) }
                show(.postils)
            }
            .sheet(isPresented: $showsContents) { PDFContentsList(controller: controller) }
            .sheet(isPresented: $showsResults) { PDFSearchResultsList(controller: controller) }
            .sheet(isPresented: $showsMarks) { PDFMarksList(controller: controller) }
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
                Text("This deletes the PDF, your writing on it, its highlights and postils, and its conversations with Claude. Cards made from it stay.")
            }
    }

    /// The PDF, with the page pill and the card composer over it.
    private var pages: some View {
        PDFKitView(pdfView: controller.pdfView)
            .ignoresSafeArea(edges: .bottom)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { readerHeight = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bookWidth = $0 }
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
            .onChange(of: isWriting) { controller.isComposerPageOpen = isWriting }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                // A long title is cut short; the page and the buttons never are.
                if bookWidth >= 480 {
                    Text(item.displayTitle).fontWeight(.semibold).lineLimit(1).truncationMode(.tail)
                    Text("  ·  ")
                }
                Text(bookWidth < 400 ? "Page \(controller.pageNumber(controller.currentPage).short)" : controller.currentPageText)
                    .monospacedDigit()
                    .fixedSize()
                    .layoutPriority(1)
            }
                .accessibilityElement(children: .combine)
                .scenarioControl(controller.currentPageText) {}
            if controller.isSearching {
                Divider().frame(height: 16)
                ProgressView().accessibilityLabel("Searching")
            }
            if controller.foundNothing {
                Divider().frame(height: 16)
                Text("Not found").foregroundStyle(.secondary).fixedSize()
                    .scenarioControl("Not Found") {}
            }
            if !controller.searchResults.hits.isEmpty {
                Divider().frame(height: 16)
                Button("Previous Result", systemImage: "chevron.up") { controller.nextSearchResult(-1) }
                    .labelStyle(.iconOnly)
                Text("\(controller.searchIndex + 1) of \(controller.searchResults.hits.count)")
                    .monospacedDigit()
                    .fixedSize()
                    .scenarioControl("Result \(controller.searchIndex + 1) of \(controller.searchResults.hits.count)") {}
                Button("Next Result", systemImage: "chevron.down") { controller.nextSearchResult() }
                    .labelStyle(.iconOnly)
                    .scenarioControl("Next Result") { controller.nextSearchResult() }
                Button("Show All") { showsResults = true }
                    .fixedSize()
                    .scenarioControl("Show All Results") { showsResults = true }
            }
            if controller.tool == .select, controller.selectedText != nil {
                Divider().frame(height: 16)
                selectionButton("Highlight", systemImage: "highlighter") { controller.highlightSelection() }
                    .scenarioControl("Highlight Selection") { controller.highlightSelection() }
                selectionButton("Postil", systemImage: "note.text.badge.plus") { controller.makePostil() }
                    .scenarioControl("Postil on Selection") { controller.makePostil() }
                // With the conversation open, the selection goes with the next message anyway.
                if !workspace.isVisible(.claude) {
                    selectionButton("Ask Claude", systemImage: "bubble.left") { controller.askAboutSelection() }
                        .scenarioControl("Ask About Selection") { controller.askAboutSelection() }
                }
                let side = controller.composer?.side.title ?? "Card"
                selectionButton("Add to \(side)", systemImage: "rectangle.stack.badge.plus") { controller.takeSelection() }
                    .scenarioControl("Add Selection to Card") { controller.takeSelection() }
            } else {
                Divider().frame(height: 16)
                ForEach([Workspace.Pane.postils, .claude].filter { !workspace.isVisible($0) }) { pane in
                    Button(pane.title, systemImage: pane.systemImage) { show(pane) }
                        .buttonStyle(PillButtonStyle())
                        .scenarioControl("Open \(pane.title)") { show(pane) }
                }
                FullScreenButton(workspace: workspace, pane: .book).buttonStyle(PillButtonStyle())
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    /// Shows a view, in front of one there isn't room for beside it.
    private func show(_ pane: Workspace.Pane) {
        guard !workspace.isVisible(pane) else { return }
        workspace.change { $0.hide(pane); $0.show(pane) }
    }

    /// Closes the open postil, and the postils if they only showed for that.
    private func finishPostil() {
        controller.finishPostil()
        if showsPostilsForOne, workspace.visible.count > 1 { workspace.change { $0.hide(.postils) } }
        showsPostilsForOne = false
    }

    /// Whether the page is too narrow for the selection's buttons in words.
    private var isPillCompact: Bool { bookWidth < 820 }

    /// A button for the selected text: its symbol alone where there's little room.
    private func selectionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isPillCompact {
                Image(systemName: systemImage).imageScale(.large).frame(minWidth: 32, minHeight: 28).contentShape(.rect)
            } else {
                Text(title)
            }
        }
        .fixedSize()
        .accessibilityLabel(title)
        .hoverEffect()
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
                .scenarioControl("PDF Redo", enabled: controller.canRedo) { controller.redo() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            // What the Pencil does right now. The names are for VoiceOver.
            Picker("Pencil", selection: $controller.tool) {
                ForEach(controller.tools) { tool in
                    Image(systemName: tool.systemImage).accessibilityLabel(tool.title).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .background {
                // One control per tool, for scenarios.
                ForEach(controller.tools) { tool in
                    Color.clear.scenarioControl("\(tool.title) Tool", selected: controller.tool == tool) {
                        controller.tool = tool
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            // Linked to the selected text, or else to the page.
            Button("Make Postil", systemImage: "note.text.badge.plus") { controller.makePostil() }
                .scenarioControl("Make Postil") { controller.makePostil() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            // On while a card is being made; off closes it.
            Toggle(isOn: Binding(get: { controller.composer != nil },
                                 set: { $0 ? controller.startCard() : closeComposer() })) {
                Label("Make Cards", systemImage: "rectangle.stack.badge.plus").labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .scenarioControl("PDF Make Cards", enabled: controller.composer == nil) {
                controller.startCard()
            }
        }
        ToolbarItem(placement: .topBarTrailing) { LayoutMenu(workspace: workspace) }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("PDF", systemImage: "ellipsis") {
                Button("Contents", systemImage: "list.bullet") { showsContents = true }
                Button("Highlights", systemImage: "highlighter") { showsMarks = true }
                Toggle("Page Thumbnails", systemImage: "square.grid.2x2", isOn: $showsThumbnails.animation())
                Button("Rename", systemImage: "pencil") {
                    draftTitle = item.title
                    isRenaming = true
                }
                Divider()
                Button("Delete PDF", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            }
            .scenarioControl("Delete This PDF") { isConfirmingDelete = true }
            .scenarioControl("Show Marks") { showsMarks = true }
            .scenarioControl("Show Contents") { showsContents = true }
        }
    }
}

/// A symbol in the page pill, in a target tall enough to hit.
private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .imageScale(.large)
            .foregroundStyle(.tint)
            .frame(minWidth: 32, minHeight: 28)
            .contentShape(.rect.inset(by: -8))
            .opacity(configuration.isPressed ? 0.4 : 1)
            .hoverEffect()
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
