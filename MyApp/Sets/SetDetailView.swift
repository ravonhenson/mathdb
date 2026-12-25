import MathDBCore
import SwiftData
import SwiftUI

/// A set: what's due, a button to study, and its cards to add, edit, reorder, suspend,
/// and delete.
struct SetDetailView: View {
    let set: ProblemSet

    @Environment(\.modelContext) private var modelContext
    @State private var isEditingSet = false
    @State private var isAddingCard = false
    @State private var cardBeingEdited: Problem?
    @State private var isStudying = false

    var body: some View {
        // Recomputed as cards change and when the view reappears after studying.
        let counts = set.studyQueue().counts
        List {
            Section {
                VStack(spacing: 14) {
                    HStack(spacing: 28) {
                        dueCount(counts.new, "New", .blue)
                        dueCount(counts.learning, "Learning", .red)
                        dueCount(counts.review, "To Review", .green)
                    }
                    Button {
                        isStudying = true
                    } label: {
                        Text("Study Now")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(counts.total == 0 && !hasLearningLater)
                    .scenarioControl("Study Now", enabled: !(counts.total == 0 && !hasLearningLater)) { isStudying = true }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
            }

            Section(set.problems.count == 1 ? "1 Card" : "\(set.problems.count) Cards") {
                if set.problems.isEmpty {
                    Button("Add a Card", systemImage: "plus") { isAddingCard = true }
                } else {
                    ForEach(set.orderedProblems) { card in
                        Button {
                            cardBeingEdited = card
                        } label: {
                            CardRow(card: card)
                        }
                        .buttonStyle(.plain)
                        .scenarioControl("Card: \(card.front)") { cardBeingEdited = card }
                        .swipeActions(edge: .leading) {
                            Button(card.isSuspended ? "Unsuspend" : "Suspend",
                                   systemImage: card.isSuspended ? "play" : "pause") {
                                card.isSuspended.toggle()
                            }
                            .tint(.yellow)
                        }
                    }
                    .onDelete(perform: deleteCards)
                    .onMove(perform: moveCards)
                }
            }
        }
        .navigationTitle(set.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Add Card", systemImage: "plus") { isAddingCard = true }
                Button("Set Options", systemImage: "slider.horizontal.3") { isEditingSet = true }
                EditButton()
            }
        }
        .sheet(isPresented: $isEditingSet) {
            SetEditorView(set: set)
        }
        .sheet(isPresented: $isAddingCard) {
            CardEditorView(set: set)
        }
        .sheet(item: $cardBeingEdited) { card in
            CardEditorView(set: set, card: card)
        }
        .fullScreenCover(isPresented: $isStudying) {
            StudyView(set: set, context: modelContext)
        }
    }

    /// Learning cards due later today can still be studied ahead.
    private var hasLearningLater: Bool {
        self.set.problems.contains { !$0.isSuspended && $0.schedule.isLearning }
    }

    private func dueCount(_ value: Int, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title.bold().monospacedDigit())
                .foregroundStyle(value == 0 ? .secondary : color)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func deleteCards(at offsets: IndexSet) {
        let ordered = set.orderedProblems
        for index in offsets {
            modelContext.delete(ordered[index])
        }
        set.updatedAt = .now
    }

    private func moveCards(from source: IndexSet, to destination: Int) {
        var ordered = set.orderedProblems
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, card) in ordered.enumerated() {
            card.sortIndex = index
        }
        set.updatedAt = .now
    }
}

/// A card's front as one line of text, and its status.
private struct CardRow: View {
    let card: Problem

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .lineLimit(2)
                    .foregroundStyle(card.isSuspended ? .secondary : .primary)
                if !card.answers.isEmpty {
                    Label("Checks answers", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(card.statusText())
                .font(.callout.monospacedDigit())
                .foregroundStyle(statusColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private var title: String {
        let summary = CardText.summary(card.front)
        if !summary.isEmpty { return summary }
        return card.frontInk == nil ? "Empty card" : "Handwritten card"
    }

    private var statusColor: Color {
        if card.isSuspended { return .secondary }
        if card.isNew { return .blue }
        return card.schedule.due <= .now ? .green : .secondary
    }
}
