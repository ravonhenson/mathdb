import Foundation

/// A postil as Claude is told about it.
public struct PostilNote: Equatable, Sendable {
    /// What Claude calls it by (`ReaderTools.shortID`).
    public var id: String
    public var page: BookPageNumber
    /// The text it's linked to; empty when it's on the whole page.
    public var quote: String
    public var typed: String
    /// What its handwriting reads as; nil without handwriting, empty when it couldn't be read.
    public var written: String?
    public var isOpen: Bool

    public init(id: String, page: BookPageNumber, quote: String, typed: String, written: String?, isOpen: Bool) {
        self.id = id
        self.page = page
        self.quote = quote
        self.typed = typed
        self.written = written
        self.isOpen = isOpen
    }

    /// "- [1a2b3c4d] Page 24 (position 43), on “product of two”: Review this".
    public var line: String { line(handwriting: written.map { $0.isEmpty ? "Handwritten (not read)" : "Handwritten, as the app misreads it at times: \($0)" }) }

    /// - Parameter handwriting: what to say of its handwriting, if it has any.
    func line(handwriting: String?) -> String {
        var parts: [String] = []
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { parts.append(typed) }
        if let handwriting { parts.append(handwriting) }
        let place = quote.isEmpty ? "on the page" : "on \u{201C}\(CardText.joinedLines(quote))\u{201D}"
        return "- [\(id)] Page \(page.short) (position \(page.index + 1)), \(place)\(isOpen ? ", open now" : ""): \(parts.isEmpty ? "(empty)" : parts.joined(separator: "\n  "))"
    }
}

extension [PostilNote] {
    /// The most that go along; a long-kept book could have more than is worth reading.
    static let limit = 30_000

    /// All of them as text, in the order given. Where that's too much, the ones nearest
    /// `page` go, and how many were left out is said.
    public func text(near page: Int) -> String {
        let lines = map(\.line)
        var kept = Set<Int>(), length = 0
        for index in indices.sorted(by: { (abs(self[$0].page.index - page), $0) < (abs(self[$1].page.index - page), $1) }) {
            length += lines[index].count + 1
            guard length <= Self.limit || kept.isEmpty else { break }
            kept.insert(index)
        }
        var text = indices.filter(kept.contains).map { String(lines[$0].prefix(Self.limit)) }.joined(separator: "\n")
        if kept.count < count { text += "\n(\(count - kept.count) more, on pages further away, aren't listed.)" }
        return text
    }
}
