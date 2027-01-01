import MathDBCore
import PDFKit
import SwiftData
import SwiftUI

/// The place in a PDF a card came from: its page, with the circled part highlighted.
/// Shown over study, so studying carries on after.
struct PDFSourceSheet: View {
    let source: PDFSource

    @Environment(\.dismiss) private var dismiss
    @Query private var pdfs: [PDFItem]

    init(source: PDFSource) {
        self.source = source
        let id = source.pdfID
        _pdfs = Query(filter: #Predicate<PDFItem> { $0.id == id })
    }

    private func pageNumber(in pdf: PDFItem) -> BookPageNumber {
        BookPageNumber(index: source.pageIndex, label: PDFStore.document(for: pdf)?.page(at: source.pageIndex)?.label)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let pdf = pdfs.first, let document = PDFStore.document(for: pdf) {
                    PDFSourcePage(document: document, source: source)
                        .ignoresSafeArea(edges: .bottom)
                        .scenarioControl("Source: \(pdf.displayTitle), page \(source.pageIndex + 1)") {}
                } else {
                    ContentUnavailableView("PDF Not Found", systemImage: "doc.questionmark",
                                           description: Text("The PDF this card came from was deleted."))
                        .scenarioControl("Source PDF Deleted") {}
                }
            }
            .navigationTitle(pdfs.first.map { "\($0.displayTitle), page \(pageNumber(in: $0).short)" } ?? "Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .scenarioControl("Close Source") { dismiss() }
                }
            }
        }
    }
}

/// A PDF scrolled to `source`'s page, with its part highlighted.
private struct PDFSourcePage: UIViewRepresentable {
    let document: PDFDocument
    let source: PDFSource

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.backgroundColor = UIColor(white: 0.86, alpha: 1)
        view.document = document
        if let page = document.page(at: source.pageIndex) {
            let rect = PDFStore.pageSpace(source.rect, on: page)
            let mark = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
            mark.color = UIColor.systemBlue.withAlphaComponent(0.3)
            page.addAnnotation(mark)
            DispatchQueue.main.async { view.go(to: rect.insetBy(dx: 0, dy: -120), on: page) }
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
