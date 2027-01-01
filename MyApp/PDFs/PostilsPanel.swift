import MathDBCore
import PencilKit
import SwiftUI

/// A book's postils: all of them in reading order, or the one that's open. With the room
/// for it, as in full screen, both side by side.
struct PostilsPanel: View {
    let controller: PDFReaderController
    let workspace: WorkspaceModel
    /// Done with the open postil.
    let onDone: () -> Void

    @State private var width: CGFloat = 0
    private var isWide: Bool { width >= 680 }

    var body: some View {
        HStack(spacing: 0) {
            if isWide || controller.postilEditor == nil {
                PostilList(controller: controller, workspace: workspace)
                    .frame(maxWidth: isWide ? 340 : .infinity)
            }
            if isWide { Divider().ignoresSafeArea(edges: .bottom) }
            if let editor = controller.postilEditor {
                PostilEditorView(controller: controller, workspace: workspace, editor: editor, isBesideList: isWide, onDone: onDone)
                    .id(ObjectIdentifier(editor))
            } else if isWide {
                ContentUnavailableView("No Postil Open", systemImage: "note.text", description: Text("Pick one from the list."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Brings Claude in beside the postils, with one attached to the next message.
private struct AskClaudeButton: View {
    let controller: PDFReaderController
    let workspace: WorkspaceModel
    let postil: UUID?

    private func press() { ask(about: postil, controller: controller, workspace: workspace) }

    var body: some View {
        if postil != nil || !workspace.isVisible(.claude) {
            Button(postil == nil ? "Ask Claude" : "Ask Claude About This Postil", systemImage: Workspace.Pane.claude.systemImage, action: press)
                .scenarioControl("Ask Claude From Postils", action: press)
        }
    }
}

private func ask(about postil: UUID?, controller: PDFReaderController, workspace: WorkspaceModel) {
    if let postil { controller.askAboutPostil(postil) }
    if !workspace.isVisible(.claude) { workspace.change { $0.hide(.claude); $0.show(.claude) } }
}

// MARK: - All of them

private struct PostilList: View {
    let controller: PDFReaderController
    let workspace: WorkspaceModel

    /// The book's table of contents, for naming where postils are; empty until it's read.
    @State private var sections: [BookSection] = []

    /// By page, in reading order.
    private var pages: [(index: Int, postils: [PostilContent])] {
        Dictionary(grouping: controller.postils, by: \.pageIndex).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if controller.postils.isEmpty {
                ContentUnavailableView {
                    Label("No Postils", systemImage: "note.text")
                } description: {
                    Text("A postil is a little note on a page. Select some text first to link it to that.")
                } actions: {
                    Button("Make Postil") { controller.makePostil() }
                        .buttonStyle(.glassProminent)
                }
                .frame(maxHeight: .infinity)
            } else {
                list
            }
        }
        .task { sections = (try? await controller.book.outline()) ?? [] }
    }

    private var header: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Postils").font(.headline)
                if !controller.postils.isEmpty {
                    Text("\(controller.postils.count) in this book").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Group {
                // The open one beside the list has its own.
                if controller.postilEditor == nil { AskClaudeButton(controller: controller, workspace: workspace, postil: nil) }
                PaneButtons(workspace: workspace, pane: .postils, controller: controller)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PanelIconButtonStyle())
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
    }

    private var list: some View {
        let current = controller.currentPage
        return ScrollViewReader { proxy in
            List {
                ForEach(pages, id: \.index) { page in
                    Section {
                        ForEach(page.postils) { postil in row(postil) }
                    } header: {
                        pageHeader(page.index)
                    }
                    .id(page.index)
                }
            }
            .listStyle(.plain)
            // Opens at the postils of the page being read, or the next ones.
            .onAppear {
                if let page = pages.first(where: { $0.index >= current }) ?? pages.last {
                    proxy.scrollTo(page.index, anchor: .top)
                }
            }
        }
    }

    private func pageHeader(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Page \(controller.pageNumber(index).short)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
            if let position = sections.position(ofPage: index) {
                Text(sections[position].title).font(.footnote).foregroundStyle(Color.secondary).lineLimit(1)
            }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }

    private func row(_ postil: PostilContent) -> some View {
        Button { controller.openPostil(postil.id) } label: {
            PostilSummary(postil: postil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(postil.id == controller.postilEditor?.id ? Color.accentColor.opacity(0.12) : nil)
        .accessibilityAddTraits(postil.id == controller.postilEditor?.id ? .isSelected : [])
        .accessibilityHint("Opens it and goes to its page")
        .scenarioControl("Postil: \(postil.title)") { controller.openPostil(postil.id) }
        .scenarioControl("Delete Postil: \(postil.title)") { controller.deletePostil(postil.id) }
        .swipeActions { deleteButton(postil) }
        .swipeActions(edge: .leading) { askButton(postil).tint(.accentColor) }
        .contextMenu {
            askButton(postil)
            deleteButton(postil)
        }
    }

    private func askButton(_ postil: PostilContent) -> some View {
        Button("Ask Claude", systemImage: Workspace.Pane.claude.systemImage) { ask(about: postil.id, controller: controller, workspace: workspace) }
    }

    private func deleteButton(_ postil: PostilContent) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { controller.deletePostil(postil.id) }
    }
}

/// What a postil is linked to and says, in a list.
struct PostilSummary: View {
    let postil: PostilContent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !postil.quote.isEmpty { PostilQuote(text: postil.quote, lines: 2) }
            let text = CardText.summary(postil.text)
            if !text.isEmpty { Text(text).lineLimit(8) }
            if !postil.drawingData.isEmpty { PostilInk(data: postil.drawingData, reading: postil.reading) }
        }
    }
}

/// The text a postil is linked to.
private struct PostilQuote: View {
    let text: String
    let lines: Int

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(lines)
            .padding(.leading, 10)
            .overlay(alignment: .leading) {
                Capsule().fill(Color(PDFReaderController.postilColor)).frame(width: 3)
            }
            .accessibilityLabel("Linked to: \(text)")
    }
}

/// A postil's handwriting, on white like the page it was written on.
private struct PostilInk: View {
    let data: Data
    let reading: String

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, 180), alignment: .leading)
            } else {
                Color.clear.frame(height: 60)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(.separator)) }
        .accessibilityElement()
        .accessibilityLabel(reading.isEmpty ? "Handwriting" : "Handwriting: \(CardText.summary(reading))")
        .task(id: data) { image = CardFaceView.image(of: data, scale: displayScale) }
    }
}

// MARK: - The open one

/// Writing a postil: typed, by hand, or both. There's nothing to save; Done just closes it.
private struct PostilEditorView: View {
    let controller: PDFReaderController
    let workspace: WorkspaceModel
    @Bindable var editor: PostilEditor
    /// The list beside it has the panel's own buttons.
    let isBesideList: Bool
    let onDone: () -> Void

    @FocusState private var isTyping: Bool

    @State private var tool = PageTool.pen
    @State private var canvas = PageCanvasController()

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 12) {
                if !editor.quote.isEmpty { PostilQuote(text: editor.quote, lines: 3) }
                TextField("Type, or write below", text: $editor.text, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($isTyping)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
                    .accessibilityLabel("Postil Text")
                    .scenarioTextField("Postil Text", text: $editor.text)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            writing
        }
        .task { await editor.page.start() }
        .onChange(of: isTyping) { _, isTyping in
            if isTyping { workspace.typing = .postils } else if workspace.typing == .postils { workspace.typing = nil }
        }
        .onChange(of: editor.text) { controller.postilChanged() }
        .onChange(of: editor.page.drawing) { controller.postilChanged() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Postil").font(.headline)
                Text("Page \(controller.pageNumber(editor.pageIndex).short)").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                AskClaudeButton(controller: controller, workspace: workspace, postil: editor.id)
                if !isBesideList { FullScreenButton(workspace: workspace, pane: .postils) }
                Button("Delete Postil", systemImage: "trash") { delete() }
                    .scenarioControl("Delete Open Postil") { delete() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PanelIconButtonStyle())
            Button("Done", action: onDone)
                .buttonStyle(.glassProminent)
                .scenarioControl("Postil Done", action: onDone)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 4)
    }

    private var writing: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 4) {
                Button("Undo", systemImage: "arrow.uturn.backward") { canvas.undo() }
                    .disabled(!canvas.canUndo)
                Button("Redo", systemImage: "arrow.uturn.forward") { canvas.redo() }
                    .disabled(!canvas.canRedo)
                Spacer(minLength: 0)
                Picker("Pencil", selection: $tool) {
                    Image(systemName: "pencil").accessibilityLabel("Postil Pen").tag(PageTool.pen)
                    Image(systemName: "eraser").accessibilityLabel("Postil Eraser").tag(PageTool.eraser)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PanelIconButtonStyle())
            .padding(.leading, 4)
            .padding(.trailing, 12)
            PageCanvasView(drawing: Bindable(editor.page).drawing, tool: tool, controller: canvas, page: editor.page.page,
                           lines: editor.page.lines, showsLines: false,
                           onSwitchTool: { tool = tool == .pen ? .eraser : .pen },
                           onVisibleRectChange: { editor.page.visibleRect = $0 })
                .id(editor.page.canvasID)
                // Writing keeps about its real size in full screen.
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .background(Color(white: 0.86))
                .overlay {
                    if editor.page.isEmpty {
                        Text("Write here with Apple Pencil")
                            .foregroundStyle(Color(white: 0.45))
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private func delete() {
        controller.deletePostil(editor.id)
        onDone()
    }
}
