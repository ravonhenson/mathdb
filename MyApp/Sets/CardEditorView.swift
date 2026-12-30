import MathDBCore
import PencilKit
import SwiftData
import SwiftUI

/// Creates or edits a card: a front and a back, each typed (with `$…$` math), written
/// with Apple Pencil and recognized into math, or kept as handwriting; and optionally
/// the answers to check a written answer against.
struct CardEditorView: View {
    let set: ProblemSet
    /// The card to edit, or `nil` to add new ones to `set`.
    let card: Problem?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigation.self) private var navigation: AppNavigation?
    @State private var front: String
    @State private var back: String
    @State private var frontInk: PKDrawing
    @State private var backInk: PKDrawing
    @State private var answers: [AcceptedAnswer]
    /// Whether each answer last rendered as valid LaTeX; `nil` while it hasn't rendered yet.
    @State private var validity: [UUID: Bool] = [:]
    /// Changes after "Add" so the form's canvases start blank for the next card.
    @State private var formID = 0
    @State private var addedCount = 0

    init(set: ProblemSet, card: Problem? = nil) {
        self.set = set
        self.card = card
        _front = State(initialValue: card?.front ?? "")
        _back = State(initialValue: card?.back ?? "")
        _frontInk = State(initialValue: Self.drawing(card?.frontInk))
        _backInk = State(initialValue: Self.drawing(card?.backInk))
        _answers = State(initialValue: card?.answers ?? [])
    }

    private var hasFront: Bool { !trimmed(front).isEmpty || !frontInk.strokes.isEmpty }

    private func noteExists(_ id: UUID) -> Bool {
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        return ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }

    private var canSave: Bool {
        hasFront && answers.allSatisfy { trimmed($0.latex).isEmpty || validity[$0.id] == true }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let card, let noteID = card.sourceNoteID {
                    if !noteExists(noteID) {
                        Section {
                            Label("The note this card was made from was deleted.", systemImage: "note.text")
                                .foregroundStyle(.secondary)
                                .scenarioControl("Source Note Deleted") {}
                        }
                    } else {
                        Section {
                            Button("Open Note", systemImage: "note.text") {
                                dismiss()
                                navigation?.openNote(noteID)
                            }
                            .scenarioControl("Open Note") {
                                dismiss()
                                navigation?.openNote(noteID)
                            }
                        } footer: {
                            Text("This card was made from a note.")
                        }
                    }
                }
                if let card, let source = card.pdfSource {
                    Section {
                        Button("Open PDF", systemImage: "doc.richtext") {
                            dismiss()
                            navigation?.showInPDF(source)
                        }
                        .scenarioControl("Open PDF") {
                            dismiss()
                            navigation?.showInPDF(source)
                        }
                    } footer: {
                        Text("This card was made from page \(source.pageIndex + 1) of a PDF.")
                    }
                }
                FaceEditor(title: "Front", text: $front, ink: $frontInk)
                FaceEditor(title: "Back", text: $back, ink: $backInk)
                answersSection
                if let card {
                    CardProgressSection(card: card)
                }
            }
            .id(formID)
            .navigationTitle(card == nil ? "New Card" : "Edit Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(addedCount > 0 ? "Done" : "Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if card == nil {
                        Button("Add", role: .confirm, action: addAndContinue)
                            .disabled(!canSave)
                            .keyboardShortcut(.return, modifiers: .command)
                    } else {
                        Button("Save", role: .confirm, action: saveEdits)
                            .disabled(!canSave)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if addedCount > 0 {
                    Text(addedCount == 1 ? "1 card added" : "\(addedCount) cards added")
                        .font(.callout)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect()
                        .padding()
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var checksAnswer: Binding<Bool> {
        Binding(get: { !answers.isEmpty }, set: { on in
            if on {
                answers = [AcceptedAnswer(latex: CardText.answer(in: back) ?? "")]
            } else {
                answers = []
                validity = [:]
            }
        })
    }

    private var answersSection: some View {
        Section {
            Toggle("Check My Written Answer", isOn: checksAnswer)
                .scenarioControl("Check My Written Answer", selected: !answers.isEmpty) {
                    checksAnswer.wrappedValue.toggle()
                }
            if !answers.isEmpty {
            ForEach($answers) { $answer in
                AnswerEditorRow(answer: $answer, defaultMatching: set.grading.matching,
                                isValid: validity[answer.id]) { ok in
                    validity[answer.id] = ok
                }
                .onChange(of: answer.latex) { validity[answer.id] = nil }
            }
            .onDelete { answers.remove(atOffsets: $0) }

            Button("Add Another Accepted Answer", systemImage: "plus") {
                answers.append(AcceptedAnswer(latex: ""))
            }
            }
        } header: {
            Text("Answer")
        } footer: {
            Text(answers.isEmpty
                 ? "For a card with one answer to write, like a derivative. When on, studying asks you to write the answer, reads it, and suggests a rating. Leave off for theorems and definitions."
                 : "What you write is correct if it matches any of these.")
        }
    }

    // MARK: - Saving

    private func addAndContinue() {
        let nextIndex = (set.problems.map(\.sortIndex).max() ?? -1) + 1
        let card = Problem(front: trimmed(front), back: trimmed(back), answers: cleanedAnswers, sortIndex: nextIndex)
        card.frontInk = Self.data(frontInk)
        card.backInk = Self.data(backInk)
        modelContext.insert(card)
        set.problems.append(card)
        set.updatedAt = .now

        // Ready for the next card, keeping the form open, like adding cards in bulk.
        addedCount += 1
        front = ""
        back = ""
        frontInk = PKDrawing()
        backInk = PKDrawing()
        answers = []
        validity = [:]
        formID += 1
    }

    private func saveEdits() {
        guard let card else { return }
        card.front = trimmed(front)
        card.back = trimmed(back)
        card.frontInk = Self.data(frontInk)
        card.backInk = Self.data(backInk)
        card.answers = cleanedAnswers
        card.updatedAt = .now
        set.updatedAt = .now
        dismiss()
    }

    private var cleanedAnswers: [AcceptedAnswer] {
        answers.compactMap { answer in
            var answer = answer
            answer.latex = trimmed(answer.latex)
            return answer.latex.isEmpty ? nil : answer
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func drawing(_ data: Data?) -> PKDrawing {
        data.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
    }

    private static func data(_ drawing: PKDrawing) -> Data? {
        drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
    }
}

/// One face of a card: text with a live preview, math written with Apple Pencil, and
/// optional handwriting kept as ink.
private struct FaceEditor: View {
    let title: String
    @Binding var text: String
    @Binding var ink: PKDrawing

    @State private var isWritingMath = false
    @State private var showsCanvas = false
    @State private var showsText = false
    @State private var canvasID = 0
    @State private var isValid = true

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Section {
            // The side as it will look on the card; the text behind it on request.
            if hasText {
                CardFaceView(text: text) { isValid = $0 }
                    .padding(8)
                    .background(.white, in: .rect(cornerRadius: 10))
                    .environment(\.colorScheme, .light)
            }
            if showsText || !hasText || !isValid {
                TextField("Text, with $x^2$ for math", text: $text, axis: .vertical)
                    .lineLimit(2...10)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
            }

            HStack {
                Button("Write Math", systemImage: "function") { isWritingMath = true }
                Spacer()
                Button(showsCanvas ? "Hide Handwriting" : "Handwriting", systemImage: "pencil.and.scribble") {
                    withAnimation { showsCanvas.toggle() }
                }
                if hasText && isValid {
                    Spacer()
                    Button(showsText ? "Hide Text" : "Edit Text and LaTeX", systemImage: "character.cursor.ibeam") {
                        withAnimation { showsText.toggle() }
                    }
                    .scenarioControl("\(title): Edit Text") { showsText.toggle() }
                }
            }
            .buttonStyle(.borderless)

            if showsCanvas {
                CanvasView(drawing: $ink)
                    .id(canvasID)
                    .frame(height: 260)
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .topTrailing) {
                        if !ink.strokes.isEmpty {
                            Button("Clear Handwriting", systemImage: "trash") {
                                ink = PKDrawing()
                                canvasID += 1
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.glass)
                            .padding(8)
                        }
                    }
            }

        } header: {
            Text(title)
        } footer: {
            if !isValid {
                Text("Some math isn't valid LaTeX yet; it shows in red.").foregroundStyle(.red)
            } else if title == "Front" {
                Text("Use $…$ for math in a sentence and $$…$$ for a displayed equation. Write Math reads your handwriting into LaTeX; Handwriting keeps it as you wrote it.")
            }
        }
        .onAppear { showsCanvas = !ink.strokes.isEmpty }
        .sheet(isPresented: $isWritingMath) {
            HandwritingLaTeXSheet(title: "Write Math", text: $text, format: { "$\($0)$" })
        }
    }
}

/// A card's study progress, with Suspend and Reset.
private struct CardProgressSection: View {
    @Bindable var card: Problem

    var body: some View {
        Section("Progress") {
            LabeledContent("Status", value: card.statusText())
            LabeledContent("Reviews", value: "\(card.schedule.reps)")
            if card.schedule.lapses > 0 {
                LabeledContent("Forgotten", value: "\(card.schedule.lapses)×")
            }
            Toggle("Suspended", isOn: $card.isSuspended)
            if !card.isNew {
                Button("Reset Progress", role: .destructive) {
                    card.schedule = .new
                }
            }
        }
    }
}

/// One accepted answer: its LaTeX, a rendered preview, and its matching rule.
private struct AnswerEditorRow: View {
    @Binding var answer: AcceptedAnswer
    let defaultMatching: AnswerMatching
    let isValid: Bool?
    let onRendered: (Bool) -> Void

    @State private var isWriting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                TextField("Answer LaTeX", text: $answer.latex, axis: .vertical)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Write with Apple Pencil", systemImage: "pencil.and.scribble") {
                    isWriting = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
            if !answer.latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                LaTeXView(latex: answer.latex, maxHeight: 120, onRendered: onRendered)
                if isValid == false {
                    Text("This isn't valid LaTeX yet.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            Picker("Matching", selection: $answer.matching) {
                Text("Set Default (\(defaultMatching.title))").tag(AnswerMatching?.none)
                ForEach(AnswerMatching.allCases) { option in
                    Text(option.title).tag(Optional(option))
                }
            }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $isWriting) {
            HandwritingLaTeXSheet(title: "Write Answer", text: $answer.latex)
        }
    }
}

extension Problem {
    /// "New", "Due", "Suspended", or when it's next due: "In 3d".
    func statusText(now: Date = .now) -> String {
        if isSuspended { return "Suspended" }
        let schedule = self.schedule
        switch schedule.phase {
        case .new:
            return "New"
        case _ where schedule.due <= now:
            return "Due"
        case .learning, .relearning:
            return "In \(Scheduler.Interval.minutes(Int(schedule.due.timeIntervalSince(now) / 60) + 1).label)"
        case .review:
            let days = StudyDay(containing: now).days(until: schedule.due)
            return days <= 0 ? "Due" : "In \(Scheduler.Interval.days(days).label)"
        }
    }
}
