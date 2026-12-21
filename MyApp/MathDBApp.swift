import SwiftUI
import SwiftData

@main struct MathDBApp: App {
    /// The Notes page's session (the home screen); created once and restored from disk.
    @State private var notesSession = NoteSession()

    var body: some Scene {
        WindowGroup {
            ContentView(notesSession: notesSession)
        }
        .modelContainer(for: ProblemSet.self)
    }
}
