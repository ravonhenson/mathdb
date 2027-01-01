import MathDBCore
import SwiftUI

/// The book's own table of contents, opened at the section being read. Tapping an entry
/// closes it and goes there.
struct PDFContentsList: View {
    let controller: PDFReaderController

    @Environment(\.dismiss) private var dismiss
    /// Nil while it's being read.
    @State private var sections: [BookSection]?

    private var current: Int? { sections?.position(ofPage: controller.currentPage) }

    var body: some View {
        NavigationStack {
            Group {
                if let sections {
                    if sections.isEmpty {
                        ContentUnavailableView("No Contents", systemImage: "list.bullet",
                                               description: Text("This PDF doesn't come with a table of contents."))
                            .scenarioControl("No Contents") {}
                    } else {
                        list(sections)
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .scenarioControl("Close Contents") { dismiss() }
                }
            }
        }
        .task { sections = (try? await controller.book.outline()) ?? [] }
    }

    private func list(_ sections: [BookSection]) -> some View {
        ScrollViewReader { proxy in
            List(Array(sections.enumerated()), id: \.offset) { position, section in
                Button { open(section) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(section.title)
                            .fontWeight(position == current ? .semibold : section.depth == 0 ? .medium : .regular)
                            .padding(.leading, CGFloat(section.depth) * 18)
                        Spacer(minLength: 12)
                        if position == current {
                            Text("You're here").font(.footnote).foregroundStyle(.tint)
                        }
                        Text(section.page?.short ?? "").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(section.page == nil)
                .accessibilityLabel(section.page.map { "\(section.title), page \($0.short)" } ?? section.title)
                .accessibilityAddTraits(position == current ? .isSelected : [])
                .scenarioControl("Section: \(section.title)", enabled: section.page != nil, selected: position == current) { open(section) }
            }
            .onAppear {
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
        }
    }

    private func open(_ section: BookSection) {
        guard let page = section.page else { return }
        controller.go(toPage: page.index)
        dismiss()
    }
}

/// Every place a search matched, with the words around it. Tapping one closes the list
/// and goes there.
struct PDFSearchResultsList: View {
    let controller: PDFReaderController

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(controller.searchResults.hits.enumerated()), id: \.offset) { position, hit in
                        Button { open(position) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(hit.match.before)\(Text(hit.match.text).bold())\(hit.match.after)").lineLimit(3)
                                Text("Page \(hit.page.short)").font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(position == controller.searchIndex ? .isSelected : [])
                        .scenarioControl("Found \(position + 1): \(hit.snippet)") { open(position) }
                    }
                } footer: {
                    if let note = controller.searchNote { Text(note) }
                }
            }
            .navigationTitle("\(controller.searchResults.total) Results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .scenarioControl("Close Results") { dismiss() }
                }
            }
        }
    }

    private func open(_ position: Int) {
        controller.showSearchResult(position)
        dismiss()
    }
}
