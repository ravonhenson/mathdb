import Foundation
import OSLog
import PDFKit
import PencilKit
import SwiftData
import UIKit

/// Imports, deletes, and reads PDFs, and turns PDF notes into cards.
///
/// An imported PDF is copied into Application Support, so it doesn't depend on where it
/// came from (a Files location may go away).
@MainActor
enum PDFStore {
    /// Where the copies live. Scenarios use their own folder.
    nonisolated(unsafe) static var directory = URL.applicationSupportDirectory.appending(path: "PDFs", directoryHint: .isDirectory)

    enum ImportError: LocalizedError {
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .unreadable: "This file isn't a PDF that can be opened."
            case .empty: "This PDF has no pages."
            }
        }
    }

    /// Copies the PDF at `url` into the app and adds it to `context`.
    @discardableResult
    static func importFile(at url: URL, into context: ModelContext) throws -> PDFItem {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url) else { throw ImportError.unreadable }
        guard document.pageCount > 0 else { throw ImportError.empty }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let item = PDFItem(title: url.deletingPathExtension().lastPathComponent, fileName: "", pageCount: document.pageCount)
        item.fileName = "\(item.id.uuidString).pdf"
        try FileManager.default.copyItem(at: url, to: item.fileURL)
        context.insert(item)
        try context.save()
        Log.persistence.info("Imported a PDF with \(document.pageCount) pages")
        return item
    }

    /// Deletes the PDF, its notes, and its file. Cards made from its notes stay.
    static func delete(_ item: PDFItem, context: ModelContext) {
        let url = item.fileURL
        context.delete(item)
        do {
            try context.save()
        } catch {
            Log.persistence.error("Couldn't delete a PDF: \(error)")
        }
        try? FileManager.default.removeItem(at: url)
    }

    static func document(for item: PDFItem) -> PDFDocument? {
        PDFDocument(url: item.fileURL)
    }

    // MARK: - Portions

    /// What's in a portion of a page: its printed text and a picture of it.
    struct Portion {
        var pageIndex: Int
        /// In page points, origin at the page's top left.
        var rect: CGRect
        var text: String
        var image: Data?
        var isTextSelection: Bool
    }

    /// The portion of `page` inside `rect`, given in PDFKit page space (origin at the
    /// bottom left).
    static func portion(of page: PDFPage, in document: PDFDocument, pageRect rect: CGRect,
                        isTextSelection: Bool, text: String? = nil) -> Portion {
        let bounds = page.bounds(for: .mediaBox)
        let clipped = rect.intersection(bounds)
        let found = text ?? page.selection(for: clipped)?.string ?? ""
        let topLeft = CGRect(x: clipped.minX - bounds.minX, y: bounds.maxY - clipped.maxY,
                             width: clipped.width, height: clipped.height)
        return Portion(pageIndex: document.index(for: page), rect: topLeft,
                       text: found.trimmingCharacters(in: .whitespacesAndNewlines),
                       image: image(of: page, in: clipped)?.pngData(), isTextSelection: isTextSelection)
    }

    /// A picture of `rect` (page space) of `page`, at twice its printed size.
    static func image(of page: PDFPage, in rect: CGRect, scale: CGFloat = 2) -> UIImage? {
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: rect.size))
            let cg = context.cgContext
            // PDF space is y-up; flip, then move the portion to the origin.
            cg.translateBy(x: 0, y: rect.height)
            cg.scaleBy(x: 1, y: -1)
            cg.translateBy(x: -rect.minX, y: -rect.minY)
            page.draw(with: .mediaBox, to: cg)
        }
    }

    /// `rect` (page points, top-left origin) in PDFKit page space.
    static func pageSpace(_ rect: CGRect, on page: PDFPage) -> CGRect {
        let bounds = page.bounds(for: .mediaBox)
        return CGRect(x: rect.minX + bounds.minX, y: bounds.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: - Cards

    /// Makes one card per note, in `set`: by default the portion on the front and the
    /// writing on the back; `swapped` turns that around. Each note remembers its card.
    @discardableResult
    static func makeCards(from notes: [PDFNote], in set: ProblemSet, swapped: Bool,
                          context: ModelContext) throws -> [Problem] {
        var next = (set.problems.map(\.sortIndex).max() ?? -1) + 1
        var cards: [Problem] = []
        for note in notes {
            let portionText = note.isTextSelection ? escaped(note.quotedText) : ""
            let portionImage = note.isTextSelection && !note.quotedText.isEmpty ? nil : note.snapshot
            let writing = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let writingInk = note.drawing.flatMap { $0.strokes.isEmpty ? nil : $0.dataRepresentation() }

            let card = Problem(front: swapped ? writing : portionText,
                               back: swapped ? portionText : writing, sortIndex: next)
            next += 1
            if swapped {
                card.frontInk = writingInk
                card.backImage = portionImage
            } else {
                card.frontImage = portionImage
                card.backInk = writingInk
            }
            if !swapped, let answer = answer(in: writing) {
                card.answers = [AcceptedAnswer(latex: answer)]
            }
            card.sourcePDFNoteID = note.id
            card.set = set
            context.insert(card)
            note.cardID = card.id
            note.updatedAt = .now
            cards.append(card)
        }
        set.updatedAt = .now
        try context.save()
        Log.persistence.info("Made \(cards.count) cards from PDF notes")
        return cards
    }

    /// The LaTeX of a note that is just math (`$$…$$` or `$…$`, as Write Math enters it), to
    /// check written answers against. Nil for prose, mixed text, or several pieces of math.
    static func answer(in writing: String) -> String? {
        let text = writing.trimmingCharacters(in: .whitespacesAndNewlines)
        for fence in ["$$", "$"] where text.hasPrefix(fence) && text.hasSuffix(fence) && text.count > 2 * fence.count {
            let inner = text.dropFirst(fence.count).dropLast(fence.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty || inner.contains("$") ? nil : inner
        }
        return nil
    }

    /// Printed text as card text: a `$` would otherwise start math.
    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "$", with: "\\$")
    }
}
