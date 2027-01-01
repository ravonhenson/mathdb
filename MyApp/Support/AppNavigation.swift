import Foundation
import Observation

/// Requests to move around the app from deep inside it, e.g. a card's Open Note.
/// `ContentView` switches tabs; `NotesView` opens the note.
@MainActor
@Observable
final class AppNavigation {
    /// An open PDF has the whole screen: no tabs, no status bar.
    var isFullScreen = false
    /// A tab to switch to; cleared once switched.
    var requestedTab: ContentView.Destination?
    /// A note to open in Notes; cleared once opened.
    var noteToOpen: UUID?
    /// A place in a PDF to show in Notes; cleared once opened.
    var pdfToOpen: PDFSource?

    func openNote(_ id: UUID) {
        noteToOpen = id
        requestedTab = .notes
    }

    func showInPDF(_ source: PDFSource) {
        pdfToOpen = source
        requestedTab = .notes
    }
}
