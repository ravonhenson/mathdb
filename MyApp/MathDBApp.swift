import OSLog
import SwiftData
import SwiftUI

@main struct MathDBApp: App {
    /// Opened once at launch. If the store can't be opened (e.g. a failed migration),
    /// the app explains instead of crashing, and the data on disk is left untouched.
    private let container: Result<ModelContainer, any Error> = Result { try ModelContainer.mathDB() }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let scenario = UIScenario.launched {
                UIScenarioHost(scenario: scenario)
            } else if NoteCardScenarioHost.isLaunched {
                NoteCardScenarioHost()
            } else if let scenario = StudyScenario.launched {
                StudyScenarioHost(scenario: scenario)
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    @ViewBuilder
    private var root: some View {
        switch container {
        case .success(let container):
            ContentView()
                .modelContainer(container)
        case .failure(let error):
            ContentUnavailableView("Couldn't Open Your Notes", systemImage: "exclamationmark.triangle",
                                   description: Text(error.localizedDescription))
                .onAppear { Log.persistence.fault("Couldn't open the store: \(error)") }
        }
    }
}
