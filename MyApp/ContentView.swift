import SwiftUI
import SwiftData

/// The app's top-level navigation. Notes is home: the app opens there, and the other
/// tabs support it. The system places the tab bar for each size.
struct ContentView: View {
    enum Destination: String {
        case notes, sets, settings
    }

    let notesSession: NoteSession

    /// Restored per window, so the selected tab survives the app being closed.
    @SceneStorage("ContentView.selectedTab") private var selection = Destination.notes

    var body: some View {
        TabView(selection: $selection) {
            Tab("Notes", systemImage: "note.text", value: .notes) {
                NotesView(session: notesSession)
            }
            Tab("Sets", systemImage: "square.stack.3d.up", value: .sets) {
                SetsView()
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsView()
            }
        }
    }
}

#Preview {
    ContentView(notesSession: NoteSession())
        .modelContainer(for: ProblemSet.self, inMemory: true)
}
