import Foundation
import Observation

/// Requests to move around the app from deep inside it, e.g. a card's Open Note.
/// `ContentView` switches tabs; `NotesView` opens the note.
@MainActor
@Observable
final class AppNavigation {
    /// A tab to switch to; cleared once switched.
    var requestedTab: ContentView.Destination?
    /// A note to open in Notes; cleared once opened.
    var noteToOpen: UUID?

    func openNote(_ id: UUID) {
        noteToOpen = id
        requestedTab = .notes
    }
}
