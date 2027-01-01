import Foundation
import OSLog
import PDFKit
import MathDBCore
import SwiftData
import UIKit

/// Imports, deletes, and reads PDFs.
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

    /// Deletes the PDF, its ink and marks, and its file. Cards made from it stay.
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

    // MARK: - Page geometry and text

    /// `rect` (page points, top-left origin) in PDFKit page space (origin at the bottom left).
    nonisolated static func pageSpace(_ rect: CGRect, on page: PDFPage) -> CGRect {
        let bounds = page.bounds(for: .mediaBox)
        return CGRect(x: rect.minX + bounds.minX, y: bounds.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// `rect` in PDFKit page space as page points from the page's top left.
    nonisolated static func topLeft(_ rect: CGRect, on page: PDFPage) -> CGRect {
        let bounds = page.bounds(for: .mediaBox)
        return CGRect(x: rect.minX - bounds.minX, y: bounds.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The start of the `userName` of every annotation the reader adds to show marks.
    /// They never go into the file, or into pictures of a page (`png(of:on:)`).
    nonisolated static let markPrefix = "mathdb:"

    /// The printed text inside `rect` (PDFKit page space) as card text; empty when the
    /// page has no text there (a figure, a scan).
    static func text(in rect: CGRect, on page: PDFPage) -> String {
        CardText.printed(page.selection(for: rect)?.string ?? "")
    }
}
