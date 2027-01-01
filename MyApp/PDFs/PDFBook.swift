import Foundation
import MathDBCore
import OSLog
import PDFKit
import PencilKit

/// Looks things up in a PDF file off the main actor, with its own copy of the document
/// (PDFKit's aren't shared between threads), so the reader's stays free to scroll. Its
/// pages are as printed: no marks, no ink.
actor PDFBook: BookLookup {
    private let url: URL
    private var opened: PDFDocument?
    /// Each page's text once it's been read; the first search reads them all.
    private var texts: [Int: String] = [:]
    private var sections: [BookSection]?

    init(url: URL) { self.url = url }

    private func document() throws -> PDFDocument {
        dispatchPrecondition(condition: .notOnQueue(.main))
        if let opened { return opened }
        guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else { throw BookLookupError.unreadable }
        opened = document
        return document
    }

    private func text(at index: Int, in document: PDFDocument) -> String {
        if let text = texts[index] { return text }
        let text = autoreleasepool { document.page(at: index)?.string ?? "" }
        texts[index] = text
        return text
    }

    private func number(_ index: Int, in document: PDFDocument) -> BookPageNumber {
        BookPageNumber(index: index, label: document.page(at: index)?.label)
    }

    // MARK: - BookLookup

    func outline() async throws -> [BookSection] {
        if let sections { return sections }
        let document = try document()
        var found: [BookSection] = []
        func add(_ parent: PDFOutline, depth: Int) {
            for position in 0..<parent.numberOfChildren {
                guard let entry = parent.child(at: position) else { continue }
                let title = CardText.joinedLines(entry.label ?? "")
                let destination = entry.destination ?? (entry.action as? PDFActionGoTo)?.destination
                let page = destination?.page
                let y = destination?.point.y
                let top = page.flatMap { page -> Double? in
                    guard let y, abs(y) < 100_000 else { return nil } // "Unspecified" is a huge number.
                    return page.bounds(for: .mediaBox).maxY - y
                }
                let index = page.map(document.index(for:)).flatMap { $0 == NSNotFound ? nil : $0 }
                if !title.isEmpty { found.append(BookSection(title: title, depth: depth, page: index.map { number($0, in: document) },
                                                           top: index == nil ? nil : top)) }
                // A damaged file can nest without end.
                if depth < 10 { add(entry, depth: depth + 1) }
            }
        }
        if let root = document.outlineRoot { add(root, depth: 0) }
        sections = found
        return found
    }

    func page(at index: Int) async throws -> BookPage { try await page(at: index, ink: nil) }

    /// The same, with handwriting (as `PDFItem.pageInk` keeps it) on the picture.
    func page(at index: Int, ink: PKDrawing?) async throws -> BookPage {
        let document = try document()
        guard (0..<document.pageCount).contains(index), let page = document.page(at: index) else {
            throw BookLookupError.noSuchPage(index: index, pageCount: document.pageCount)
        }
        let text = BookText.readable(text(at: index, in: document)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let picture = autoreleasepool(invoking: { PDFStore.png(of: page.bounds(for: .cropBox), on: page, ink: ink) }) else {
            throw BookLookupError.unreadable
        }
        return BookPage(number: number(index, in: document), text: text.isEmpty ? nil : text, picture: picture)
    }

    /// A picture of part of a page (page points from its top left), with handwriting if given.
    func picture(of area: CGRect, onPage index: Int, ink: PKDrawing?) async throws -> Data {
        let document = try document()
        guard (0..<document.pageCount).contains(index), let page = document.page(at: index) else {
            throw BookLookupError.noSuchPage(index: index, pageCount: document.pageCount)
        }
        guard let png = autoreleasepool(invoking: { PDFStore.png(of: PDFStore.pageSpace(area, on: page), on: page, ink: ink) }) else {
            throw BookLookupError.unreadable
        }
        return png
    }

    /// The chapter and section a place is in, `y` page points down a page, outermost first.
    /// Goes by where the headings are printed: real books' contents often give the wrong
    /// height on the right page.
    func sections(atPage index: Int, y: Double) async throws -> [BookSection] {
        let document = try document()
        var sections = try await outline()
        if let page = document.page(at: index) {
            let text = text(at: index, in: document)
            for (position, section) in sections.enumerated() where section.page?.index == index {
                // The last match: the first is often the running header.
                guard let pattern = BookText.pattern(for: section.title),
                      let match = BookText.matches(of: pattern, in: text).last,
                      let bounds = page.selection(for: match.range)?.bounds(for: page) else { continue }
                sections[position] = BookSection(title: section.title, depth: section.depth, page: section.page,
                                                 top: PDFStore.topLeft(bounds, on: page).minY)
            }
        }
        return sections.path(toPage: index, y: y)
    }

    func pageCount() throws -> Int { try document().pageCount }

    func search(_ query: String, limit: Int) async throws -> BookSearchResults {
        let document = try document()
        guard let pattern = BookText.pattern(for: query) else { return BookSearchResults() }
        let started = ContinuousClock.now
        var results = BookSearchResults()
        for index in 0..<document.pageCount {
            // Lets a page or the outline be read meanwhile, and a newer search replace this one.
            if index.isMultiple(of: 16) { await Task.yield() }
            try Task.checkCancellation()
            let text = text(at: index, in: document)
            if text.allSatisfy(\.isWhitespace) {
                results.pagesWithoutText += 1
                continue
            }
            let matches = BookText.matches(of: pattern, in: text)
            results.total += matches.count
            let room = limit - results.hits.count
            if room > 0, !matches.isEmpty {
                let page = number(index, in: document)
                results.hits += matches.prefix(room).map { BookHit(page: page, match: $0) }
            }
        }
        Log.export.info("Searched \(document.pageCount) pages in \((ContinuousClock.now - started).description, privacy: .public): \(results.total) matches")
        return results
    }
}
