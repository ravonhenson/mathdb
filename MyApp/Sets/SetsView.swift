import MathDBCore
import SwiftData
import SwiftUI

/// Studying: everything due across sets with one button, mixed (interleaved practice
/// beats one topic at a time for math), then each set to study or open on its own.
struct SetsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ProblemSet.updatedAt, order: .reverse) private var sets: [ProblemSet]

    @State private var isCreatingSet = false
    @State private var setPendingDeletion: ProblemSet?
    @State private var path: [ProblemSet] = []
    @State private var isStudyingAll = false

    var body: some View {
        // Recomputed as cards change and when studying ends.
        let counts = sets.map { $0.studyQueue().counts }
        let total = StudyQueue.Counts(new: counts.map(\.new).reduce(0, +),
                                      learning: counts.map(\.learning).reduce(0, +),
                                      review: counts.map(\.review).reduce(0, +))
        NavigationStack(path: $path) {
            Group {
                if sets.isEmpty {
                    ContentUnavailableView {
                        Label("No Cards Yet", systemImage: "rectangle.stack")
                    } description: {
                        Text("Make cards from a note or a PDF with Make Cards, or start a set here.")
                    } actions: {
                        Button("New Set") { isCreatingSet = true }
                            .buttonStyle(.glass)
                    }
                } else {
                    List {
                        Section {
                            StudyAllHeader(counts: total, setCount: sets.count) { isStudyingAll = true }
                        }
                        Section("Sets") {
                            ForEach(Array(zip(sets, counts)), id: \.0.id) { set, counts in
                                NavigationLink(value: set) {
                                    ProblemSetRow(set: set, counts: counts)
                                }
                                .scenarioControl(set.title) { path.append(set) }
                                .contextMenu {
                                    Button("Delete Set\u{2026}", systemImage: "trash", role: .destructive) {
                                        setPendingDeletion = set
                                    }
                                }
                                .swipeActions {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        setPendingDeletion = set
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Study")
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
            .fullScreenCover(isPresented: $isStudyingAll) {
                StudyView(sets: sets, title: "All Sets", context: modelContext)
            }
            .scenarioControl("Study All Due", enabled: total.total > 0) { isStudyingAll = true }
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

/// What's due across every set, and the button to study it all.
private struct StudyAllHeader: View {
    let counts: StudyQueue.Counts
    let setCount: Int
    let study: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(counts.total == 0 ? "All caught up" : "Due today")
                    .font(.title2.bold())
                Text(counts.total == 0
                     ? "Nothing is due. Cards come back here when they're due."
                     : DueText.summary(counts))
                    .foregroundStyle(.secondary)
            }
            Button(action: study) {
                Text(setCount > 1 ? "Study All Due" : "Study Now")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(counts.total == 0)
            if setCount > 1 && counts.total > 0 {
                Text("Cards from all your sets, mixed together.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
    }
}

/// A set's title, card count, and what's due, in words.
struct ProblemSetRow: View {
    let set: ProblemSet
    let counts: StudyQueue.Counts

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(set.title)
                .font(.headline)
                .lineLimit(2)
            HStack(spacing: 6) {
                if let folder = set.folder {
                    Label(folder.displayName, systemImage: "folder")
                        .labelStyle(.titleAndIcon)
                    Text("·")
                }
                Text(set.problems.count == 1 ? "1 card" : "\(set.problems.count) cards")
                if counts.total > 0 {
                    Text("·")
                    Text(DueText.summary(counts))
                        .foregroundStyle(.blue)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// What's due, in words: "3 to review, 2 new".
enum DueText {
    static func summary(_ counts: StudyQueue.Counts) -> String {
        var parts: [String] = []
        let due = counts.learning + counts.review
        if due > 0 { parts.append("\(due) to review") }
        if counts.new > 0 { parts.append("\(counts.new) new") }
        return parts.isEmpty ? "Nothing due" : parts.joined(separator: ", ")
    }
}

#Preview {
    SetsView()
        .modelContainer(for: ProblemSet.self, inMemory: true)
}
