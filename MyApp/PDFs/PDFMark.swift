import CoreGraphics
import Foundation
import SwiftData

/// A highlight in a PDF. Deleted with its PDF. The app reads and writes it whole, as
/// `content`.
@Model
final class PDFMark {
    @Attribute(.unique) var id: UUID
    var pdf: PDFItem?
    /// Counting from 0.
    var pageIndex: Int
    /// JSON of `[CGRect]` (see `PDFMarkContent.areas`).
    var areaData: Data
    var text: String
    var createdAt: Date

    init(_ content: PDFMarkContent) {
        id = content.id
        pageIndex = content.pageIndex
        areaData = (try? JSONEncoder().encode(content.areas)) ?? Data()
        text = content.text
        createdAt = content.createdAt
    }

    var content: PDFMarkContent {
        get {
            PDFMarkContent(id: id, pageIndex: pageIndex,
                           areas: (try? JSONDecoder().decode([CGRect].self, from: areaData)) ?? [],
                           text: text, createdAt: createdAt)
        }
        set {
            pageIndex = newValue.pageIndex
            areaData = (try? JSONEncoder().encode(newValue.areas)) ?? Data()
            text = newValue.text
        }
    }
}

/// A highlight's values, apart from the store: what the reader draws, lists and undoes.
nonisolated struct PDFMarkContent: Identifiable, Equatable, Sendable {
    var id = UUID()
    /// Counting from 0.
    var pageIndex: Int
    /// What's marked, in page points from the page's top left: one rect per line.
    var areas: [CGRect]
    var text: String
    var createdAt = Date.now

    /// All of it in one rect.
    var bounds: CGRect { areas.dropFirst().reduce(areas.first ?? .zero) { $0.union($1) } }

    /// What the list calls it.
    var title: String { text.isEmpty ? "No text here" : text }
}
