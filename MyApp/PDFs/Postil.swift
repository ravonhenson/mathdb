import CoreGraphics
import Foundation
import MathDBCore
import Observation
import PencilKit
import SwiftData

/// A little note in a PDF, linked to some of its text or to a whole page. Deleted with
/// its PDF. The app reads and writes it whole, as `content`.
@Model
final class Postil {
    @Attribute(.unique) var id: UUID
    var pdf: PDFItem?
    /// Counting from 0.
    var pageIndex: Int
    /// JSON of `[CGRect]` (see `PostilContent.areas`).
    var areaData: Data
    var quote: String
    var text: String
    /// `PKDrawing` data; empty without handwriting.
    @Attribute(.externalStorage) var drawingData: Data
    var reading: String
    var createdAt: Date
    var updatedAt: Date

    init(_ content: PostilContent) {
        id = content.id
        pageIndex = content.pageIndex
        areaData = (try? JSONEncoder().encode(content.areas)) ?? Data()
        quote = content.quote
        text = content.text
        drawingData = content.drawingData
        reading = content.reading
        createdAt = content.createdAt
        updatedAt = content.updatedAt
    }

    var content: PostilContent {
        get {
            PostilContent(id: id, pageIndex: pageIndex,
                          areas: (try? JSONDecoder().decode([CGRect].self, from: areaData)) ?? [],
                          quote: quote, text: text, drawingData: drawingData, reading: reading,
                          createdAt: createdAt, updatedAt: updatedAt)
        }
        set {
            pageIndex = newValue.pageIndex
            areaData = (try? JSONEncoder().encode(newValue.areas)) ?? Data()
            quote = newValue.quote
            text = newValue.text
            drawingData = newValue.drawingData
            reading = newValue.reading
            updatedAt = newValue.updatedAt
        }
    }
}

/// A postil's values, apart from the store: what the reader draws, lists and undoes.
nonisolated struct PostilContent: Identifiable, Equatable, Sendable {
    var id = UUID()
    /// Counting from 0.
    var pageIndex: Int
    /// The linked text, in page points from the page's top left: one rect per line. Empty
    /// when it's linked to the whole page.
    var areas: [CGRect] = []
    /// The linked text itself.
    var quote = ""
    /// What was typed: plain text, with math between dollar signs.
    var text = ""
    /// `PKDrawing` data; empty without handwriting.
    var drawingData = Data()
    /// What the handwriting reads as, as card text. Empty until it's been read.
    var reading = ""
    var createdAt = Date.now
    var updatedAt = Date.now

    /// The linked text in one rect; nil when it's linked to the whole page.
    var bounds: CGRect? { areas.first.map { areas.dropFirst().reduce($0) { $0.union($1) } } }

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && drawingData.isEmpty }

    /// Its words in short: what's typed, else what's written.
    var title: String {
        [text, reading].lazy.map(CardText.summary).first { !$0.isEmpty } ?? "Handwriting"
    }
}

/// The postil open in the panel: its text, and a small page to write on.
///
/// The page is a note page of its own, so handwriting is read the same way as a note's.
/// Its `Note` is never stored; the postil keeps the ink.
@Observable
final class PostilEditor: Identifiable {
    /// The postil as it was when opened; nil when it's new.
    let original: PostilContent?
    private let start: PostilContent
    var text: String
    let page: NoteEditorModel
    @ObservationIgnored private let startDrawing: PKDrawing

    var id: UUID { start.id }
    var pageIndex: Int { start.pageIndex }
    var areas: [CGRect] { start.areas }
    var quote: String { start.quote }

    /// Narrower than a note's page: writing keeps its size in the panel.
    static let pageGeometry = PageGeometry(width: 420, horizontalMargin: 24)

    init(_ content: PostilContent, isNew: Bool) {
        original = isNew ? nil : content
        start = content
        text = content.text
        let drawing = (try? PKDrawing(data: content.drawingData)) ?? PKDrawing()
        page = NoteEditorModel(note: Note(drawing: drawing), page: Self.pageGeometry)
        startDrawing = page.drawing
    }

    /// The postil as it is now.
    var content: PostilContent {
        var content = start
        let hasNewInk = page.drawing != startDrawing
        if hasNewInk {
            content.drawingData = page.drawing.strokes.isEmpty ? Data() : page.drawing.dataRepresentation()
        }
        content.text = text
        if hasNewInk || !isReading { content.reading = reading }
        if hasNewInk || text != start.text { content.updatedAt = .now }
        return content
    }

    /// What the handwriting reads as so far.
    var reading: String { CardDraft.text(of: Set(page.lines.indices), lines: page.lines, page: page.page) }

    var isReading: Bool { page.isRecognizing || page.lines.contains(where: \.isPending) }

    /// Waits until all of the handwriting is read, for a while.
    func finishReading() async {
        let deadline = ContinuousClock.now + .seconds(15)
        while isReading, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(200)) }
    }
}
