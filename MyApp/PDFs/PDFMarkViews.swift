import MathDBCore
import SwiftUI

/// A PDF's highlights in page order. Tapping one closes the list and goes to it.
struct PDFMarksList: View {
    let controller: PDFReaderController

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if controller.marks.isEmpty {
                    ContentUnavailableView("No Highlights", systemImage: "highlighter",
                                           description: Text("Select text and tap Highlight."))
                } else {
                    List(controller.marks) { mark in row(mark) }
                }
            }
            .navigationTitle("Highlights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .scenarioControl("Close Marks") { dismiss() }
                }
            }
        }
    }

    private func row(_ mark: PDFMarkContent) -> some View {
        Button { show(mark) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(mark.title).lineLimit(3)
                Text("Page \(controller.pageNumber(mark.pageIndex).short)  ·  \(mark.createdAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .scenarioControl("Mark: \(mark.title)") { show(mark) }
        .scenarioControl("Delete Mark: \(mark.title)") { controller.deleteMark(mark.id) }
        .swipeActions { deleteButton(mark) }
        .contextMenu { deleteButton(mark) }
    }

    private func deleteButton(_ mark: PDFMarkContent) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { controller.deleteMark(mark.id) }
    }

    private func show(_ mark: PDFMarkContent) {
        controller.show(mark)
        dismiss()
    }
}
