import MathDBCore
import SwiftData
import SwiftUI

/// The card being made from a PDF, as a strip along the bottom of the reader (see
/// `CardStrip`). The PDF stays usable above it: circles and selections go to the side
/// that's highlighted. Writing a side by hand opens a small note page above the strip,
/// only when asked for; typing (and the LaTeX of read math) is behind each side's Edit.
struct CardComposerPanel: View {
    @Bindable var composer: CardComposer
    /// Whether the page to write the side by hand is open.
    @Binding var isWriting: Bool
    /// The writing page's height.
    @Binding var writeHeight: CGFloat
    /// The tallest the writing page may get.
    let maxWriteHeight: CGFloat
    let onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ProblemSet.title) private var sets: [ProblemSet]
    @State private var dragStart: CGFloat?
    @State private var editing: CardComposer.Side?

    static let minWriteHeight: CGFloat = 180

    private var clampedWriteHeight: CGFloat {
        min(max(writeHeight, Self.minWriteHeight), max(maxWriteHeight, Self.minWriteHeight))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isWriting {
                handle
                ComposerPage(page: composer.page, side: composer.side) { isWriting = false }
                    .id(composer.side)
                    .frame(height: clampedWriteHeight)
            }
            CardStrip(front: slot(.front), back: slot(.back),
                      setTitle: currentSetTitle, setChoices: sets, newSetTitle: composer.newSetTitle,
                      setID: $composer.setID, canAdd: composer.canAdd, addControl: "PDF Add Card",
                      onAdd: addCard, status: status, onDone: onClose,
                      checksAnswer: composer.checkableAnswer == nil ? nil : $composer.checksAnswer) {
                circleModeMenu
                Toggle(isOn: $isWriting.animation()) {
                    Label("Write by Hand", systemImage: "pencil.and.scribble")
                }
                .toggleStyle(.button)
                .scenarioControl("Composer Write", selected: isWriting) { isWriting.toggle() }
            }
            .popover(item: $editing, arrowEdge: .bottom) { side in
                SideTextEditor(title: side.title, text: side == .front ? $composer.front : $composer.back)
            }
        }
        .padding(14)
        .frame(maxWidth: 900)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .background {
            // Scenario names for what's done by tapping a side or its buttons.
            Color.clear
                .scenarioTextField("Composer Text", text: $composer.text)
                .scenarioControl("Close Composer", action: onClose)
                .scenarioControl("Clear Side") { composer.clearSide() }
            if let message = composer.message {
                Color.clear.scenarioControl("Composer: \(message)") {}
            }
        }
        .task { await composer.start() }
    }

    private func slot(_ side: CardComposer.Side) -> CardSlot {
        CardSlot(isFront: side == .front, isActive: composer.side == side,
                 text: composer.cardText(side),
                 hint: "Circle it on the page, write it, or type it",
                 isReading: composer.isReading(side),
                 onSelect: { composer.side = side },
                 onClear: { composer.clear(side) },
                 onEdit: {
                     composer.side = side
                     editing = side
                 },
                 aliases: ["Composer \(side.title)"])
    }

    private var status: String? {
        if let message = composer.message { return message }
        if composer.mathReads > 0 { return "Reading the math…" }
        if composer.isReading { return "Reading your writing…" }
        return nil
    }

    /// Drag to make the writing page taller or shorter.
    private var handle: some View {
        Capsule()
            .fill(.secondary)
            .frame(width: 44, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(.rect)
            .gesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? clampedWriteHeight
                        dragStart = start
                        writeHeight = min(max(start - value.translation.height, Self.minWriteHeight), maxWriteHeight)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityLabel("Resize Writing Page")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: writeHeight = min(clampedWriteHeight + 80, maxWriteHeight)
                case .decrement: writeHeight = max(clampedWriteHeight - 80, Self.minWriteHeight)
                @unknown default: break
                }
            }
            .scenarioControl("Grow Composer") { writeHeight = maxWriteHeight }
    }

    private var currentSetTitle: String {
        sets.first { $0.id == composer.setID }?.title ?? composer.newSetTitle
    }

    /// How circles are read: printed text, math (a picture read by the server), or auto.
    private var circleModeMenu: some View {
        Menu {
            Picker("Read Circles As", selection: $composer.circleMode) {
                ForEach(InkMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if composer.mathReader == nil {
                Text("Math needs the math server, which isn't set up.")
            }
        } label: {
            Label("Circles: \(composer.circleMode.title)", systemImage: "lasso")
        }
        .fixedSize()
        .background {
            ForEach(InkMode.allCases) { mode in
                Color.clear.scenarioControl("Circle Reads \(mode.title)", selected: composer.circleMode == mode) {
                    composer.circleMode = mode
                }
            }
        }
    }

    private func addCard() {
        do {
            try composer.addCard(sets: sets, context: modelContext)
        } catch {
            composer.report(error)
        }
    }
}

/// Typing a side: plain text, with math between dollar signs. What was read from the
/// PDF shows here as its LaTeX, to fix by hand.
private struct SideTextEditor: View {
    let title: String
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(title) Text").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.glassProminent)
                    .scenarioControl("Done Editing") { dismiss() }
            }
            TextField("Type the \(title.lowercased())", text: $text, axis: .vertical)
                .lineLimit(3...10)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
            Text("Put math between dollar signs, like $x^2$. Math on its own line goes between $$ and $$.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(width: 460)
    }
}

/// A small note page to write a card side on: read line by line as text or math, like a
/// note, with undo and the eraser. Its bar says which side it's for.
private struct ComposerPage: View {
    @Bindable var page: NoteEditorModel
    let side: CardComposer.Side
    let onHide: () -> Void

    @State private var tool = PageTool.pen
    @State private var controller = PageCanvasController()
    @AppStorage(AppSettings.Key.notesShowsDetectedLines) private var showsDetectedLines = true

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            PageCanvasView(drawing: $page.drawing, tool: tool, controller: controller,
                           page: page.page, lines: page.lines, showsLines: showsDetectedLines,
                           onTapLine: { line, point in
                               page.toggleKind(of: line, at: point, undoManager: controller.undoManager)
                           },
                           onSwitchTool: { tool = tool == .pen ? .eraser : .pen },
                           onVisibleRectChange: { page.visibleRect = $0 })
                .id(page.canvasID)
                .background(Color(white: 0.86))
                .overlay {
                    if page.isEmpty {
                        Text("Write the \(side.title.lowercased()) here, as text or math")
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                    }
                }
        }
        .clipShape(.rect(cornerRadius: 12))
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Text("Writing the \(side.title)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(CardTint.color(side == .front)))
            Button("Undo", systemImage: "arrow.uturn.backward") { controller.undo() }
                .labelStyle(.iconOnly)
                .disabled(!controller.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { controller.redo() }
                .labelStyle(.iconOnly)
                .disabled(!controller.canRedo)
            Toggle(isOn: Binding(get: { tool == .eraser }, set: { tool = $0 ? .eraser : .pen })) {
                Label("Eraser", systemImage: "eraser")
            }
            .toggleStyle(.button)
            Spacer()
            PenModePicker(mode: $page.penMode)
            Button("Hide", action: onHide)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

/// What new strokes are read as, in words.
struct PenModePicker: View {
    @Binding var mode: InkMode

    var body: some View {
        Picker("Write As", selection: $mode) {
            ForEach(InkMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityLabel("Write As")
    }
}
