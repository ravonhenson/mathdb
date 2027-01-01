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
    /// The folder it's in, if any (`Folder`).
    var folder: Folder?
    /// Highlights, in no particular order.
    @Relationship(deleteRule: .cascade, inverse: \PDFMark.pdf) var marks: [PDFMark] = []
    /// Postils, in no particular order.
    @Relationship(deleteRule: .cascade, inverse: \Postil.pdf) var postils: [Postil] = []
    /// Conversations with Claude about it, in no particular order.
    @Relationship(deleteRule: .cascade, inverse: \ChatConversation.pdf) var conversations: [ChatConversation] = []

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
