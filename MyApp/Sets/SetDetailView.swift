import MathDBCore
import SwiftData
import SwiftUI

/// A set: what's due and Study Now, then its cards. On a wide iPad window the cards are
/// a list beside the selected card, typeset, with its actions (the HIG's split view for
/// a list and its detail); in a narrow window, tapping a card opens it to edit.
struct SetDetailView: View {
    let set: ProblemSet

    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isEditingSet = false
    @State private var isAddingCard = false
    @State private var cardBeingEdited: Problem?
    @State private var cardPendingDeletion: Problem?
    @State private var isStudying = false
    @State private var selectedID: UUID?
    @State private var width: CGFloat = 1000

    var body: some View {
        // Recomputed as cards change and when the view reappears after studying.
        let counts = set.studyQueue().counts
        let cards = set.orderedProblems
        Group {
            if sizeClass == .regular && !cards.isEmpty {
                HStack(spacing: 0) {
                    // The card gets the larger share: math needs the width.
                    list(cards, counts: counts)
                        .frame(width: min(400, max(280, width * 0.4)))
                    Divider()
                    CardDetailPane(card: selected(in: cards), edit: { cardBeingEdited = $0 },
                                   delete: { cardPendingDeletion = $0 })
                }
            } else {
                list(cards, counts: counts)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle(set.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Add Card", systemImage: "plus") { isAddingCard = true }
                Button("Set Options", systemImage: "slider.horizontal.3") { isEditingSet = true }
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
        .confirmationDialog("Delete this card?", isPresented: Binding(
            get: { cardPendingDeletion != nil }, set: { if !$0 { cardPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Delete Card", role: .destructive) {
                if let cardPendingDeletion { delete(cardPendingDeletion) }
                cardPendingDeletion = nil
            }
        } message: {
            Text("Its study history goes with it.")
        }
        .background {
            Color.clear.scenarioControl("Confirm Delete Card") {
                if let cardPendingDeletion { delete(cardPendingDeletion) }
                cardPendingDeletion = nil
            }
        }
    }

    private func selected(in cards: [Problem]) -> Problem? {
        cards.first { $0.id == selectedID } ?? cards.first
    }

    private func list(_ cards: [Problem], counts: StudyQueue.Counts) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(counts.total == 0 ? "Nothing due" : DueText.summary(counts))
                        .font(.headline)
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
            }

            Section(cards.count == 1 ? "1 Card" : "\(cards.count) Cards") {
                if cards.isEmpty {
                    Button("Add a Card", systemImage: "plus") { isAddingCard = true }
                } else {
                    ForEach(cards) { card in
                        let isSelected = sizeClass == .regular && selected(in: cards)?.id == card.id
                        Button {
                            if sizeClass == .regular { selectedID = card.id } else { cardBeingEdited = card }
                        } label: {
                            CardRow(card: card)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(isSelected ? Color.accentColor.opacity(0.14) : nil)
                        .scenarioControl("Card: \(card.front)", selected: isSelected) {
                            if sizeClass == .regular { selectedID = card.id } else { cardBeingEdited = card }
                        }
                        .contextMenu { CardActions(card: card, edit: { cardBeingEdited = card },
                                                   delete: { cardPendingDeletion = card }) }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { cardPendingDeletion = card }
                        }
                    }
                }
            }
        }
    }

    /// Learning cards due later today can still be studied ahead.
    private var hasLearningLater: Bool {
        self.set.problems.contains { !$0.isSuspended && $0.schedule.isLearning }
    }

    private func delete(_ card: Problem) {
        if selectedID == card.id { selectedID = nil }
        modelContext.delete(card)
        set.updatedAt = .now
    }
}

/// Edit, Suspend, Reset Progress and Delete: a card's menu, wherever it shows.
private struct CardActions: View {
    @Bindable var card: Problem
    let edit: () -> Void
    let delete: () -> Void

    var body: some View {
        Button("Edit Card", systemImage: "pencil", action: edit)
        Button(card.isSuspended ? "Unsuspend" : "Suspend",
               systemImage: card.isSuspended ? "play" : "pause") { card.isSuspended.toggle() }
        if !card.isNew {
            Button("Reset Progress", systemImage: "arrow.counterclockwise") { card.schedule = .new }
        }
        Divider()
        Button("Delete Card\u{2026}", systemImage: "trash", role: .destructive, action: delete)
    }
}

/// The selected card: both sides typeset as in study, where it came from, its
/// progress, and its actions.
private struct CardDetailPane: View {
    let card: Problem?
    let edit: (Problem) -> Void
    let delete: (Problem) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigation.self) private var navigation: AppNavigation?

    var body: some View {
        if let card {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    side("Front", card.front, card.frontInk)
                    side("Back", card.back, card.backInk)
                    HStack(spacing: 10) {
                        Button("Edit", systemImage: "pencil") { edit(card) }
                            .buttonStyle(.glassProminent)
                            .scenarioControl("Edit Card") { edit(card) }
                        Menu {
                            CardActions(card: card, edit: { edit(card) }, delete: { delete(card) })
                        } label: {
                            Label("More", systemImage: "ellipsis")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.glass)
                        .scenarioControl("Delete Card") { delete(card) }
                        if let source = card.pdfSource {
                            Button("Show in PDF", systemImage: "doc.richtext") { navigation?.showInPDF(source) }
                                .buttonStyle(.glass)
                        } else if let noteID = card.sourceNoteID, noteExists(noteID) {
                            Button("Open Note", systemImage: "note.text") { navigation?.openNote(noteID) }
                                .buttonStyle(.glass)
                        }
                    }
                    .lineLimit(1)
                    .fixedSize()
                    facts(card)
                }
                .padding(24)
                .id(card.id)
            }
            .background(Color(.systemGroupedBackground))
        } else {
            ContentUnavailableView("No Card Selected", systemImage: "rectangle.on.rectangle")
        }
    }

    private func noteExists(_ id: UUID) -> Bool {
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        return ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }

    private func side(_ title: String, _ text: String, _ ink: Data?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            CardSurface {
                if text.isEmpty && ink == nil {
                    Text("Empty").foregroundStyle(.secondary)
                } else {
                    CardFaceView(text: text, ink: ink)
                }
            }
        }
    }

    private func facts(_ card: Problem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Status", value: card.statusText())
            LabeledContent("Reviews", value: "\(card.schedule.reps)")
            if card.schedule.lapses > 0 {
                LabeledContent("Forgotten", value: "\(card.schedule.lapses)×")
            }
            LabeledContent("Checks a written answer", value: card.answers.isEmpty ? "No" : "Yes")
        }
        .font(.callout)
        .padding()
        .background(.background, in: .rect(cornerRadius: 16))
    }
}

/// A card's front as one line of readable text, and its status.
private struct CardRow: View {
    let card: Problem

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .lineLimit(2)
                    .foregroundStyle(card.isSuspended ? .secondary : .primary)
                if !card.answers.isEmpty {
                    Label("Checks your answer", systemImage: "checkmark.circle")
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
        if card.frontInk != nil { return "Handwritten card" }
        let back = CardText.summary(card.back)
        return back.isEmpty ? "Empty card" : "(No front) \(back)"
    }

    private var statusColor: Color {
        if card.isSuspended { return .secondary }
        if card.isNew { return .blue }
        return card.schedule.due <= .now ? .green : .secondary
    }
}
