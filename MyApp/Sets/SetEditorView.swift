import MathDBCore
import SwiftData
import SwiftUI

/// Creates a new set, or edits an existing set's title, study options, and grading.
struct SetEditorView: View {
    /// The set to edit, or `nil` to create a new one.
    let set: ProblemSet?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var title: String
    @State private var grading: GradingSettings
    @State private var study: StudySettings

    init(set: ProblemSet? = nil) {
        self.set = set
        _title = State(initialValue: set?.title ?? "")
        _grading = State(initialValue: set?.grading ?? .default)
        _study = State(initialValue: set?.study ?? .default)
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("Title", text: $title)
                }
                Section {
                    Stepper("New cards a day: \(study.newCardsPerDay)", value: $study.newCardsPerDay, in: 0...500, step: 5)
                } footer: {
                    Text("Cards you haven't studied yet start at most this many a day, so reviews don't pile up.")
                }
                Section {
                    NavigationLink("Advanced") {
                        Form {
                            StudySettingsSection(study: $study)
                            GradingSettingsSection(grading: $grading)
                        }
                        .navigationTitle("Advanced")
                    }
                    .scenarioControl("Advanced Set Options") {}
                } footer: {
                    Text("Scheduling and answer checking. The defaults suit most sets.")
                }
            }
            .navigationTitle(set == nil ? "New Set" : "Set Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .confirm, action: save)
                        .disabled(trimmedTitle.isEmpty)
                }
            }
        }
    }

    private func save() {
        if let set {
            set.title = trimmedTitle
            set.grading = grading
            set.study = study
            set.updatedAt = .now
        } else {
            modelContext.insert(ProblemSet(title: trimmedTitle, grading: grading, study: study))
        }
        dismiss()
    }
}

/// The per-set study options under Advanced: the review limit, retention, and steps.
struct StudySettingsSection: View {
    @Binding var study: StudySettings

    var body: some View {
        Section {
            Stepper("Reviews a day: \(study.reviewsPerDay)", value: $study.reviewsPerDay, in: 10...5000, step: 10)
        } header: {
            Text("Daily Limit")
        } footer: {
            Text("Reviews past this wait for tomorrow.")
        }

        Section {
            LabeledContent("Remember") {
                HStack {
                    Slider(value: $study.desiredRetention, in: 0.7...0.97, step: 0.01)
                        .frame(maxWidth: 260)
                    Text(study.desiredRetention, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }
            LabeledContent("Learning steps") {
                StepsField(steps: $study.learningSteps)
            }
            LabeledContent("Relearning steps") {
                StepsField(steps: $study.relearningSteps)
            }
        } header: {
            Text("Scheduling")
        } footer: {
            Text("Cards come back when you'd have this chance of remembering them; higher means more reviews. Steps are minutes between showings of a new or forgotten card before it moves to days, such as \u{201C}1 10\u{201D}.")
        }
    }
}

/// Minutes as space-separated numbers, e.g. "1 10".
private struct StepsField: View {
    @Binding var steps: [Int]
    @State private var text = ""

    var body: some View {
        TextField("Minutes", text: $text)
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .onAppear { text = steps.map(String.init).joined(separator: " ") }
            .onChange(of: text) {
                steps = text.split(whereSeparator: { $0 == " " || $0 == "," })
                    .compactMap { Int($0) }
                    .filter { $0 > 0 }
            }
    }
}

/// The per-set grading options: answer matching and time thresholds.
struct GradingSettingsSection: View {
    @Binding var grading: GradingSettings

    var body: some View {
        Section {
            Picker("Answer Matching", selection: $grading.matching) {
                ForEach(AnswerMatching.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            if grading.matching == .tolerance {
                LabeledContent("Tolerance") {
                    TextField("Tolerance", value: $grading.tolerance, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Answers")
        } footer: {
            Text("The default for this set. Each accepted answer can choose its own.")
        }

        Section {
            // Easy must stay below Good; the ranges keep them ordered (and valid).
            Stepper("Easy: under \(grading.easyUnderMinutes) min", value: $grading.easyUnderMinutes,
                    in: 1...max(1, grading.goodUnderMinutes - 1))
            Stepper("Good: under \(grading.goodUnderMinutes) min", value: $grading.goodUnderMinutes,
                    in: min(grading.easyUnderMinutes + 1, 240)...240)
            Stepper("Pause after \(grading.idleTimeoutMinutes) min idle", value: $grading.idleTimeoutMinutes,
                    in: 1...30)
        } header: {
            Text("Suggested Ratings")
        } footer: {
            Text("When a card checks written answers, a rating is suggested: by time spent if the answer is right (slower than Good is Hard), Again if it's wrong. You always choose the rating. The timer pauses when there's no Apple Pencil activity.")
        }
    }
}

#Preview {
    SetEditorView()
        .modelContainer(for: ProblemSet.self, inMemory: true)
}
