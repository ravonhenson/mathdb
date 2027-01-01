import Foundation

/// Looking things up in a book: what the reader's Contents and Search use, and what an
/// agent helping with the book will call. Implementations do their work off the main actor.
public protocol BookLookup: Sendable {
    /// The book's own table of contents, in order; empty when it has none.
    func outline() async throws -> [BookSection]
    /// A page's text and picture. `index` counts from 0.
    func page(at index: Int) async throws -> BookPage
    /// Where `query` appears, in page order: at most `limit` places, with the total.
    func search(_ query: String, limit: Int) async throws -> BookSearchResults
}

public enum BookLookupError: Error, Equatable, LocalizedError {
    case unreadable
    case noSuchPage(index: Int, pageCount: Int)

    public var errorDescription: String? {
        switch self {
        case .unreadable: "The book can't be opened."
        case .noSuchPage(let index, let count): "There's no page \(index + 1); the book has \(count)."
        }
    }
}

/// A page's place in the file and the number printed on it, which differ when a book has
/// a cover and a preface ("24" on the file's 43rd page).
public struct BookPageNumber: Hashable, Sendable {
    /// Counting from 0.
    public let index: Int
    /// What's printed, where it isn't just the place in the file.
    public let printed: String?

    /// - Parameter label: the page's label in the file, if any.
    public init(index: Int, label: String?) {
        self.index = index
        let label = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        printed = label.isEmpty || label == "\(index + 1)" ? nil : label
    }

    /// The number to look for on the page: "24", or "43" when none is known.
    public var short: String { printed ?? "\(index + 1)" }

    /// "Page 24 (43 of 566)", or "Page 43 of 566" when they agree.
    public func text(of pageCount: Int) -> String {
        printed.map { "Page \($0) (\(index + 1) of \(pageCount))" } ?? "Page \(index + 1) of \(pageCount)"
    }
}

/// An entry in a book's table of contents.
public struct BookSection: Hashable, Sendable {
    public let title: String
    /// 0 for a chapter, 1 for its sections, and so on.
    public let depth: Int
    /// Where it starts; nil when the entry points nowhere.
    public let page: BookPageNumber?
    /// How far down that page it starts, in page points; nil when the entry doesn't say.
    public let top: Double?

    public init(title: String, depth: Int, page: BookPageNumber?, top: Double? = nil) {
        self.top = top
        self.title = title
        self.depth = depth
        self.page = page
    }
}

extension [BookSection] {
    /// The position of the section a page is in: the last one starting on or before it.
    /// With `y`, the one that far down the page is in, leaving out those starting below.
    public func position(ofPage index: Int, y: Double = .infinity) -> Int? {
        /// An entry may point a little below the top of its heading.
        let slack = 12.0
        var best: (position: Int, page: Int)?
        for (position, section) in enumerated() {
            guard let start = section.page?.index, start <= index, start >= best?.page ?? 0,
                  start < index || (section.top ?? 0) <= y + slack else { continue }
            best = (position, start)
        }
        return best?.position
    }

    /// The section a page (or a place `y` down it) is in with the ones around it,
    /// outermost first.
    public func path(toPage index: Int, y: Double = .infinity) -> [BookSection] {
        guard let position = position(ofPage: index, y: y) else { return [] }
        var path = [self[position]]
        for section in self[..<position].reversed() where section.depth < path[0].depth {
            path.insert(section, at: 0)
        }
        return path
    }
}

/// One page, for reading.
public struct BookPage: Sendable {
    public let number: BookPageNumber
    /// The page's text, line by line; nil when it has none (a scan, a figure). Printed
    /// math comes out scrambled: trust the picture for it.
    public let text: String?
    /// The page as printed, as PNG.
    public let picture: Data

    public init(number: BookPageNumber, text: String?, picture: Data) {
        self.number = number
        self.text = text
        self.picture = picture
    }

    /// The text, or a sentence saying there is none.
    public var textOrNote: String { text ?? "This page has no text. See its picture." }
}

public struct BookSearchResults: Sendable, Equatable {
    public var hits: [BookHit]
    /// How many places matched, also past the limit.
    public var total: Int
    /// Pages that couldn't be searched because they have no text.
    public var pagesWithoutText: Int

    public init(hits: [BookHit] = [], total: Int = 0, pagesWithoutText: Int = 0) {
        self.hits = hits
        self.total = total
        self.pagesWithoutText = pagesWithoutText
    }
}

/// One place a search matched.
public struct BookHit: Hashable, Sendable {
    public let page: BookPageNumber
    public let match: BookText.Match

    public init(page: BookPageNumber, match: BookText.Match) {
        self.page = page
        self.match = match
    }

    /// The match with the words around it.
    public var snippet: String { match.before + match.text + match.after }
}
