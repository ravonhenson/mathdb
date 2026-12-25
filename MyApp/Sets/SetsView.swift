import MathDBCore
import SwiftData
import SwiftUI

/// All problem sets: create, open, and delete.
struct SetsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ProblemSet.updatedAt, order: .reverse) private var sets: [ProblemSet]

    @State private var isCreatingSet = false
    @State private var setPendingDeletion: ProblemSet?
    @State private var path: [ProblemSet] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if sets.isEmpty {
                    ContentUnavailableView {
                        Label("No Sets", systemImage: "square.stack.3d.up")
                    } description: {
                        Text("A set is a deck of cards to study: typed or handwritten, with math.")
                    } actions: {
                        Button("New Set") { isCreatingSet = true }
                            .buttonStyle(.glassProminent)
                    }
                } else {
                    List {
                        ForEach(sets) { set in
                            NavigationLink(value: set) {
                                ProblemSetRow(set: set)
                            }
                            .scenarioControl(set.title) { path.append(set) }
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    setPendingDeletion = set
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Sets")
            .navigationDestination(for: ProblemSet.self) { set in
                SetDetailView(set: set)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Set", systemImage: "plus") { isCreatingSet = true }
                }
            }
            .sheet(isPresented: $isCreatingSet) {
                SetEditorView()
            }
            .confirmationDialog(
                "Delete \u{201C}\(setPendingDeletion?.title ?? "")\u{201D}?",
                isPresented: Binding(
                    get: { setPendingDeletion != nil },
                    set: { if !$0 { setPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Set", role: .destructive) {
                    if let setPendingDeletion {
                        modelContext.delete(setPendingDeletion)
                    }
                    setPendingDeletion = nil
                }
            } message: {
                Text("This deletes the set, all of its cards, and their study history. This can't be undone.")
            }
        }
    }
}

/// A set's title, card count, and what's due today: new, learning, and review.
struct ProblemSetRow: View {
    let set: ProblemSet

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(set.title)
                    .font(.headline)
                Text(set.problems.count == 1 ? "1 card" : "\(set.problems.count) cards")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StudyCountsView(counts: set.studyQueue().counts)
        }
    }
}

#Preview {
    SetsView()
        .modelContainer(for: ProblemSet.self, inMemory: true)
}
