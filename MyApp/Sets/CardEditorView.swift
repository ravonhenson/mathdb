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

    private var hasFront: Bool { !trimmed(front).isEmpty || !frontInk.strokes.isEmpty || card?.frontImage != nil }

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
                if let picture = card?.frontImage.flatMap(UIImage.init(data:)) {
                    CardPictureSection(title: "Front Picture", picture: picture)
                }
                FaceEditor(title: "Front", text: $front, ink: $frontInk)
                if let picture = card?.backImage.flatMap(UIImage.init(data:)) {
                    CardPictureSection(title: "Back Picture", picture: picture)
                }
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

    private var answersSection: some View {
        Section {
            ForEach($answers) { $answer in
                AnswerEditorRow(answer: $answer, defaultMatching: set.grading.matching,
                                isValid: validity[answer.id]) { ok in
                    validity[answer.id] = ok
                }
                .onChange(of: answer.latex) { validity[answer.id] = nil }
            }
            .onDelete { answers.remove(atOffsets: $0) }

            Button("Add Accepted Answer", systemImage: "plus") {
                answers.append(AcceptedAnswer(latex: ""))
            }
        } header: {
            Text("Check Written Answers")
        } footer: {
            Text(answers.isEmpty
                 ? "Optional. Add an accepted answer and studying shows an Answer box: what you write there is read and checked, and a rating is suggested from the result and your time."
                 : "A written answer is correct if it matches any of these.")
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
/// A card face's picture (a portion of a PDF), shown above the face's text.
private struct CardPictureSection: View {
    let title: String
    let picture: UIImage

    var body: some View {
        Section {
            Image(uiImage: picture)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 200)
        } header: {
            Text(title)
        } footer: {
            Text("From a PDF note.")
        }
    }
}

private struct FaceEditor: View {
    let title: String
    @Binding var text: String
    @Binding var ink: PKDrawing

    @State private var isWritingMath = false
    @State private var showsCanvas = false
    @State private var canvasID = 0
    @State private var isValid = true

    var body: some View {
        Section {
            TextField("Text, with $x^2$ for math", text: $text, axis: .vertical)
                .lineLimit(2...10)
                .autocorrectionDisabled()

            HStack {
                Button("Write Math", systemImage: "function") { isWritingMath = true }
                Spacer()
                Button(showsCanvas ? "Hide Handwriting" : "Handwriting", systemImage: "pencil.and.scribble") {
                    withAnimation { showsCanvas.toggle() }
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

            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                CardFaceView(text: text) { isValid = $0 }
                    .padding(8)
                    .background(.white, in: .rect(cornerRadius: 10))
                    .environment(\.colorScheme, .light)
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
