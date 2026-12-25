import SwiftUI
import SwiftData

/// The app's top-level navigation. Notes is home: the app opens there, and the other
/// tabs support it. The system places the tab bar for each size.
struct ContentView: View {
    enum Destination: String {
        case notes, sets, settings
    }

    /// Restored per window, so the selected tab survives the app being closed.
    @SceneStorage("ContentView.selectedTab") private var selection = Destination.notes
    @State private var navigation = AppNavigation()

    var body: some View {
        TabView(selection: $selection) {
            Tab("Notes", systemImage: "note.text", value: .notes) {
                NotesView()
            }
            Tab("Sets", systemImage: "square.stack.3d.up", value: .sets) {
                SetsView()
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsView()
            }
        }
        .environment(navigation)
        .scenarioControl("Notes", selected: selection == .notes) { selection = .notes }
        .scenarioControl("Sets", selected: selection == .sets) { selection = .sets }
        .scenarioControl("Settings", selected: selection == .settings) { selection = .settings }
        .onChange(of: navigation.requestedTab) { _, tab in
            guard let tab else { return }
            selection = tab
            navigation.requestedTab = nil
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Note.self, ProblemSet.self], inMemory: true)
}
