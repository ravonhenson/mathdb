import SwiftUI
import SwiftData
import UIKit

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
                    .toolbar(navigation.isFullScreen ? .hidden : .automatic, for: .tabBar)
            }
            Tab("Study", systemImage: "rectangle.stack", value: .sets) {
                SetsView()
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsView()
            }
        }
        .statusBarHidden(navigation.isFullScreen)
        .onChange(of: navigation.isFullScreen) { _, isFull in
            guard !isFull else { return }
            Task {
                // Once as the tabs come back, and again when they're surely there.
                for wait in [50, 350] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    Self.makeRoomForTabs()
                }
            }
        }
        .environment(navigation)
        .scenarioControl("Notes", selected: selection == .notes) { selection = .notes }
        .scenarioControl("Study", selected: selection == .sets) { selection = .sets }
        .scenarioControl("Settings", selected: selection == .settings) { selection = .settings }
        .onChange(of: navigation.requestedTab) { _, tab in
            guard let tab else { return }
            selection = tab
            navigation.requestedTab = nil
        }
    }

    /// When the tabs come back after full screen, the system can leave an open PDF's toolbar
    /// where it was, underneath them. A change of the safe area, undone before
    /// anything is drawn, makes it work out the tabs' room again.
    private static func makeRoomForTabs() {
        func all(_ controller: UIViewController) -> [UIViewController] { [controller] + controller.children.flatMap(all) }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for case let tabs as UITabBarController in windows.compactMap(\.rootViewController).flatMap(all) {
            let top = tabs.additionalSafeAreaInsets.top
            tabs.additionalSafeAreaInsets.top = top + 1
            tabs.view.layoutIfNeeded()
            tabs.additionalSafeAreaInsets.top = top
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Note.self, ProblemSet.self], inMemory: true)
}
