import CoreGraphics
import Foundation
import PencilKit
import SwiftData

/// An imported PDF: the file (copied into the app, see `PDFStore`), where reading left
/// off, and the free ink written on its pages.
@Model
final class PDFItem {
    @Attribute(.unique) var id: UUID
    var title: String
    /// The copy's file name in `PDFStore.directory`.
    var fileName: String
    var pageCount: Int
    var createdAt: Date
    var updatedAt: Date
    /// The page reading left off on, counting from 0.
    var lastPageIndex: Int = 0
    /// Ink on the pages: JSON of `[page index: PKDrawing data]`, each drawing in page
    /// points with the origin at the page's top left (see `PDFPageInk`).
    @Attribute(.externalStorage) var inkData: Data = Data()

    @Relationship(deleteRule: .cascade, inverse: \PDFNote.pdf)
    var notes: [PDFNote] = []

    init(title: String, fileName: String, pageCount: Int) {
        id = UUID()
        self.title = title
        self.fileName = fileName
        self.pageCount = pageCount
        createdAt = .now
        updatedAt = .now
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled PDF" : trimmed
    }

    var fileURL: URL { PDFStore.directory.appending(path: fileName) }

    /// Each page's ink, by page index.
    var pageInk: [Int: PKDrawing] {
        get {
            guard !inkData.isEmpty,
                  let entries = try? JSONDecoder().decode([Int: Data].self, from: inkData) else { return [:] }
            return entries.compactMapValues { try? PKDrawing(data: $0) }
        }
        set {
            let entries = newValue.filter { !$0.value.strokes.isEmpty }.mapValues { $0.dataRepresentation() }
            inkData = (try? JSONEncoder().encode(entries)) ?? Data()
        }
    }
}

/// A note tied to a portion of a PDF page: the portion (its region, the printed text in
/// it, and a picture of it) and what the user wrote about it, typed or handwritten,
/// which may be nothing. Its own object: listed in `PDFNotesView` and made into cards.
@Model
final class PDFNote {
    @Attribute(.unique) var id: UUID
    var pdf: PDFItem?
    /// Counting from 0.
    var pageIndex: Int
    /// The portion, in page points with the origin at the page's top left.
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// The printed text in the portion; empty if there is none (a figure, a scan).
    var quotedText: String
    /// Whether the portion was a text selection rather than a box. A selection's text is
    /// clean prose, so cards use it; a box may hold math, so cards use its picture.
    var isTextSelection: Bool
    /// A PNG of the portion, as printed.
    @Attribute(.externalStorage) var snapshot: Data?
    /// What the user typed.
    var text: String = ""
    /// What the user wrote, as `PKDrawing` data.
    @Attribute(.externalStorage) var ink: Data?
    /// The card made from this note, if any.
    var cardID: UUID?
    var createdAt: Date
    var updatedAt: Date

    init(pdf: PDFItem, pageIndex: Int, rect: CGRect, quotedText: String, isTextSelection: Bool, snapshot: Data?) {
        id = UUID()
        self.pdf = pdf
        self.pageIndex = pageIndex
        x = rect.minX
        y = rect.minY
        width = rect.width
        height = rect.height
        self.quotedText = quotedText
        self.isTextSelection = isTextSelection
        self.snapshot = snapshot
        createdAt = .now
        updatedAt = .now
    }

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    var hasWriting: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !(drawing?.strokes.isEmpty ?? true)
    }

    var drawing: PKDrawing? { ink.flatMap { try? PKDrawing(data: $0) } }
}
