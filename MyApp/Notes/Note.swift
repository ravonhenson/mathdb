import Foundation
import MathDBCore
import PencilKit
import SwiftData

/// A handwritten note. The handwriting is the source of truth; its LaTeX layer
/// (`NoteDocument`) is recomputed from the ink and exported as a typeset PDF.
@Model
final class Note {
    var id: UUID = UUID()
    var title: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// The `PKDrawing`'s data representation, in page coordinates (`PageGeometry`).
    @Attribute(.externalStorage) var drawingData: Data = Data()
    /// Each stroke's `InkMode`, keyed by `StrokeID` (see `strokeModes`).
    var strokeModesData: Data = Data()
    /// The first recognized line, shown in the notes list. Derived from the ink; kept
    /// here so the list doesn't have to read every note's handwriting.
    var summary: String = ""
    /// The pen mode last used in this note (an `InkMode` raw value), so each note
    /// reopens in the mode you were writing in, and a new note starts in Auto.
    var penModeRaw: String = InkMode.auto.rawValue
    /// The folder it's in, if any (`Folder`).
    var folder: Folder?

    init(title: String = "", drawing: PKDrawing = PKDrawing()) {
        self.title = title
        drawingData = drawing.dataRepresentation()
    }

    /// The title to show, with a fallback for untitled notes.
    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Note" : trimmed
    }

    var penMode: InkMode {
        get { InkMode(rawValue: penModeRaw) ?? .auto }
        set { penModeRaw = newValue.rawValue }
    }

    var drawing: PKDrawing {
        (try? PKDrawing(data: drawingData)) ?? PKDrawing()
    }

    var strokeModes: [StrokeID: InkMode] {
        get {
            guard let entries = try? JSONDecoder().decode([StrokeModeEntry].self, from: strokeModesData) else {
                return [:]
            }
            return Dictionary(entries.map { ($0.stroke, $0.mode) }, uniquingKeysWith: { _, last in last })
        }
        set {
            let entries = newValue.map { StrokeModeEntry(stroke: $0.key, mode: $0.value) }
            strokeModesData = (try? JSONEncoder().encode(entries)) ?? Data()
        }
    }
}

private nonisolated struct StrokeModeEntry: Codable {
    var stroke: StrokeID
    var mode: InkMode
}
