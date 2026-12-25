import MathDBCore
import PencilKit
import SwiftUI

/// Fixes how one line was read: shows the line's ink and its reading, and lets the user
/// type what it really says, or say the reading is right. With "Save Handwriting
/// Samples" on, either one keeps the line as a sample (`HandwritingSamples`).
struct LineFixSheet: View {
    let session: NoteEditorModel
    /// Index of the line in `session.lines`.
    let index: Int

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var text = ""
    @State private var problem: LineCorrection.Problem?
    @State private var original = ""
    @State private var inkImage: UIImage?

    private var line: NoteLine? { session.lines.indices.contains(index) ? session.lines[index] : nil }
    private var isUnchanged: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines) == original }
    private var collects: Bool { HandwritingSamples.isEnabled }

    var body: some View {
        NavigationStack {
            Form {
                Section("Handwriting") {
                    if let inkImage {
                        Image(uiImage: inkImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 120)
                            .accessibilityLabel("Line \(index + 1) handwriting")
                    }
                    LabeledContent("Read as") {
                        Text(original.isEmpty ? "Nothing" : original)
                            .monospaced()
                            .textSelection(.enabled)
                    }
                }

                Section {
                    TextField("What the line says", text: $text, axis: .vertical)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .lineLimit(1...4)
                        .scenarioTextField("Line Text", text: $text)
                        .onChange(of: text) { problem = nil }
                    if let preview {
                        CardFaceView(text: preview)
                            .accessibilityLabel("Preview")
                    }
                } header: {
                    Text("It says")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem {
                            Text(problem.message).foregroundStyle(.red)
                        }
                        Text("Math is LaTeX, like 3x^{2}. In a line of text, put math between $ signs: Let $x=4$.")
                        Text(collects
                             ? "This line will be saved as a handwriting sample on this iPad."
                             : "To help improve reading, turn on Save Handwriting Samples in Settings.")
                    }
                }
            }
            .navigationTitle("Line \(index + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .scenarioControl("Cancel Fix") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isUnchanged && !original.isEmpty {
                        Button("Reading Is Right") { confirm() }
                            .scenarioControl("Reading Is Right") { confirm() }
                    } else {
                        Button("Save") { save() }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .scenarioControl("Save Fix",
                                             enabled: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { save() }
                    }
                }
            }
        }
        .onAppear(perform: load)
    }

    /// The typed text as card text, for the rendered preview.
    private var preview: String? {
        guard let line, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let kind: InkKind = line.composition == .math || (line.composition == nil && line.mode != .text) ? .math : .text
        guard case .success(let runs) = LineCorrection.runs(from: text, defaultKind: kind, previous: [],
                                                            strokeLefts: [0]) else { return nil }
        if runs.count == 1, runs[0].kind == .math { return "$$\(runs[0].content)$$" }
        return LineCorrection.text(of: runs)
    }

    private func load() {
        guard let line else { return }
        original = line.readingText ?? ""
        text = original
        let strokes = session.drawing.strokes
        let picked = line.strokeIndices.filter(strokes.indices.contains).map { strokes[$0] }
        let drawing = PKDrawing(strokes: picked)
        guard !drawing.bounds.isEmpty else { return }
        inkImage = drawing.image(from: drawing.bounds.insetBy(dx: -8, dy: -8), scale: displayScale)
    }

    private func save() {
        if let problem = session.correct(lineAt: index, to: text) {
            self.problem = problem
        } else {
            dismiss()
        }
    }

    private func confirm() {
        session.confirm(lineAt: index)
        dismiss()
    }
}
