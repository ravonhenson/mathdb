import MathDBCore
import SwiftUI
import UIKit

/// The floating tray over the page: recognition status, a typeset preview of the
/// note's LaTeX layer (laid out as the exported PDF will be), each line's reading, and
/// the LaTeX source. Collapses to just the status row.
struct DocumentPanel: View {
    let document: NoteDocument
    let lines: [NoteLine]
    let isRecognizing: Bool
    let errorMessage: String?
    /// Lines whose reading the user typed in, by index.
    var fixedLines: Set<Int> = []
    /// Opens the fix sheet for the line at this index.
    var onFixLine: ((Int) -> Void)? = nil

    @State private var isExpanded = true
    @State private var showsSource = false
    @State private var showsLines = false
    @State private var previewHeight: CGFloat = 44

    private static let maxPreviewHeight: CGFloat = 220
    @State private var renderFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            if isExpanded {
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    preview
                    if !lines.isEmpty {
                        linesDisclosure
                    }
                    if document.hasContent {
                        sourceDisclosure
                    }
                }
            }
        }
        .padding()
        // Corners follow the screen's corners when the tray sits near them.
        .glassEffect(.regular, in: ConcentricRectangle(corners: .concentric(minimum: 20), isUniform: true))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if isRecognizing {
                ProgressView()
            }
            Spacer()
            Button("Copy LaTeX Document", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = document.texSource
            }
            .labelStyle(.iconOnly)
            .disabled(!document.hasContent)
            Button(isExpanded ? "Collapse" : "Expand",
                   systemImage: isExpanded ? "chevron.down" : "chevron.up") {
                withAnimation { isExpanded.toggle() }
            }
            .labelStyle(.iconOnly)
        }
    }

    @ViewBuilder
    private var preview: some View {
        // Keep the web view alive while empty so KaTeX loads only once.
        ZStack {
            // The web view takes the full height of the math, and this scroll view shows
            // at most `maxPreviewHeight` of it, so a long document scrolls instead of
            // being cut off.
            ScrollView(.vertical) {
                // A failed render is flagged on the source disclosure rather than opening it,
                // so the tray stays small enough to keep writing.
                DocumentPreviewView(document: document) { ok in
                    renderFailed = !ok
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { previewHeight = $0 }
            }
            .frame(height: min(previewHeight, Self.maxPreviewHeight))
            .scrollBounceBehavior(.basedOnSize)
            .opacity(document.isEmpty ? 0 : 1)
            .accessibilityHidden(document.isEmpty)

            if document.isEmpty {
                Text("Write with Apple Pencil. Pick Auto, Math, or Text before writing; switch to Math mid-sentence for inline math, or tap a line (or an outlined piece of math) to switch it. Write side by side for columns. Leave a gap to start a new paragraph. Touch and hold a box to move its line.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Each detected line and what it was read as, numbered as on the page.
    private var linesDisclosure: some View {
        DisclosureGroup(isExpanded: $showsLines) {
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                    ForEach(lines) { line in
                        GridRow {
                            Text("\(line.id + 1)")
                                .monospacedDigit()
                                .bold()
                                .foregroundStyle(Self.color(for: line.status))
                            Text(fixedLines.contains(line.id) ? "\(Self.kindLabel(for: line)), fixed"
                                                              : Self.kindLabel(for: line))
                                .foregroundStyle(.secondary)
                            lineDetail(line)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let onFixLine {
                                Button("Fix Line \(line.id + 1)", systemImage: "pencil") { onFixLine(line.id) }
                                    .labelStyle(.iconOnly)
                                    .disabled(line.isPending)
                                    .scenarioControl("Fix Line \(line.id + 1)", enabled: !line.isPending) {
                                        onFixLine(line.id)
                                    }
                            }
                        }
                    }
                }
                .font(.callout)
            }
            .frame(maxHeight: 120)
            .padding(.top, 4)
        } label: {
            Label("Lines", systemImage: "list.number")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .scenarioControl("Lines List", selected: showsLines) { showsLines.toggle() }
    }

    @ViewBuilder
    private func lineDetail(_ line: NoteLine) -> some View {
        switch line.status {
        case .pending:
            Text("Waiting to be read…").foregroundStyle(.secondary)
        case .recognized(let runs) where runs.count == 1 && runs[0].kind == .math:
            Text(runs[0].content).monospaced().textSelection(.enabled)
        case .recognized:
            Text(line.readingText ?? "").textSelection(.enabled)
        case .failed(let error):
            Text(error.message).foregroundStyle(.red)
        }
    }

    /// "Math", "Text", or "Text + math", noting when Auto decided it.
    private static func kindLabel(for line: NoteLine) -> String {
        let kind = switch line.composition {
        case .math: "Math"
        case .text: "Text"
        case .mixed: "Text + math"
        case nil: "Auto"
        }
        return line.mode == .auto && line.composition != nil ? "\(kind) (auto)" : kind
    }

    private static func color(for status: NoteLine.Status) -> Color {
        switch status {
        case .pending: .orange
        case .recognized: .green
        case .failed: .red
        }
    }

    private var sourceDisclosure: some View {
        DisclosureGroup(isExpanded: $showsSource) {
            ScrollView {
                Text(document.texSource)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120)
            .padding(.top, 4)
        } label: {
            Label(renderFailed ? "LaTeX source (couldn't render)" : "LaTeX source",
                  systemImage: "chevron.left.forwardslash.chevron.right")
                .font(.subheadline)
                .foregroundStyle(renderFailed ? .red : .secondary)
        }
    }

    private var status: String {
        guard !lines.isEmpty else { return "No lines yet" }
        var parts = [lines.count == 1 ? "1 line" : "\(lines.count) lines"]
        let failed = lines.filter { if case .failed = $0.status { true } else { false } }.count
        if failed > 0 {
            parts.append("\(failed) couldn't be read")
        }
        if isRecognizing {
            parts.append("reading…")
        }
        return parts.joined(separator: " · ")
    }
}

#Preview {
    let lines = [
        NoteLine(id: 0, bounds: CGRect(x: 80, y: 40, width: 300, height: 30), strokeIndices: [0], mode: .text,
                 status: .recognized([
                     NoteRun(kind: .text, content: "Suppose", bounds: .zero, strokeIndices: [0]),
                     NoteRun(kind: .math, content: "f", bounds: .zero, strokeIndices: [0]),
                     NoteRun(kind: .text, content: "is differentiable. Then", bounds: .zero, strokeIndices: [0]),
                 ])),
        NoteLine(id: 1, bounds: CGRect(x: 80, y: 80, width: 200, height: 30), strokeIndices: [1], mode: .auto,
                 status: .recognized([NoteRun(kind: .math, content: "f'(x)=2x+2", bounds: .zero, strokeIndices: [1])])),
    ]
    DocumentPanel(document: NoteDocument(title: "Lemma 1", lines: lines, page: .letter), lines: lines,
                  isRecognizing: false, errorMessage: nil)
        .padding()
}
