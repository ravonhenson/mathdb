import SwiftUI
import UIKit

/// The floating tray over the page: recognition status, a typeset preview of the
/// whole document, and its LaTeX source. Collapses to just the status row.
struct DocumentPanel: View {
    let document: NoteDocument
    let lines: [NoteLine]
    let isRecognizing: Bool
    let errorMessage: String?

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
                    if document.hasMath {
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
            .disabled(!document.hasMath)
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
                LaTeXView(latex: document.previewLaTeX, maxHeight: .infinity) { ok in
                    renderFailed = !ok
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { previewHeight = $0 }
            }
            .frame(height: min(previewHeight, Self.maxPreviewHeight))
            .scrollBounceBehavior(.basedOnSize)
            .opacity(document.isEmpty ? 0 : 1)
            .accessibilityHidden(document.isEmpty)

            if document.isEmpty {
                Text("Write math with Apple Pencil. Each line becomes an equation; leave a gap to start a new block. Touch and hold a line's box to move it.")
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
                            lineDetail(line.status)
                                .frame(maxWidth: .infinity, alignment: .leading)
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
    }

    @ViewBuilder
    private func lineDetail(_ status: NoteLine.Status) -> some View {
        switch status {
        case .pending:
            Text("Waiting to be read…").foregroundStyle(.secondary)
        case .recognized(let latex):
            Text(latex).monospaced().textSelection(.enabled)
        case .failed(let message):
            Text(message).foregroundStyle(.red)
        }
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
        NoteLine(id: 0, bounds: CGRect(x: 80, y: 40, width: 200, height: 30), strokeIndices: [0],
                 status: .recognized("f(x)=x^{2}+2x")),
        NoteLine(id: 1, bounds: CGRect(x: 80, y: 80, width: 200, height: 30), strokeIndices: [1],
                 status: .recognized("f'(x)=2x+2")),
    ]
    DocumentPanel(document: NoteDocument(lines: lines, page: .letter), lines: lines,
                  isRecognizing: false, errorMessage: nil)
        .padding()
}
