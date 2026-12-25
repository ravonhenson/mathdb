import MathDBCore
import PencilKit
import SwiftData
import SwiftUI

/// Studies a set: shows each card's front, gives a note page to work it out on with
/// Apple Pencil (line boxes, math/text reading, tap a box to switch it), reveals the
/// back (checking the last line written when the card has accepted answers), and takes
/// a rating.
///
/// Keyboard: Space shows the answer, 1–4 rate, ⌘Z undoes the last rating.
struct StudyView: View {
    let set: ProblemSet
    let context: ModelContext
    /// Made once when the view appears, not in `init`: the parent re-renders often and
    /// each init would otherwise build a throwaway session.
    @State private var session: StudySession?
    @Environment(\.dismiss) private var dismiss

    init(set: ProblemSet, context: ModelContext) {
        self.set = set
        self.context = context
    }

    /// Shows a session made elsewhere (scenarios).
    init(session: StudySession, context: ModelContext) {
        self.set = session.set
        self.context = context
        _session = State(initialValue: session)
    }

    var body: some View {
        Group {
            if let session {
                StudyContentView(session: session)
            } else {
                Color(.systemGroupedBackground)
            }
        }
        .onAppear {
            if session == nil { session = StudySession(set: set, context: context) }
        }
        .onDisappear { session?.end() }
    }
}

private struct StudyContentView: View {
    let session: StudySession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .question, .answer:
                    if let card = session.card {
                        StudyCardView(session: session, card: card)
                    }
                case .waiting(let until):
                    waiting(until: until)
                case .finished:
                    finished
                }
            }
            .navigationTitle(session.set.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    StudyCountsView(counts: session.counts, current: session.card?.schedule.phase)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Undo Rating", systemImage: "arrow.uturn.backward.circle") { session.undo() }
                        .disabled(!session.canUndo)
                        .keyboardShortcut("z")
                        .help("Take back the last rating and show that card again")
                }
            }
        }
    }

    private func waiting(until date: Date) -> some View {
        ContentUnavailableView {
            Label("Nothing Due Yet", systemImage: "hourglass")
                .scenarioControl("Nothing Due Yet") {}
        } description: {
            Text("A card you're learning comes back \(date, style: .relative). Wait here, or study it now.")
        } actions: {
            Button("Study Ahead") { session.studyAhead() }
                .buttonStyle(.glassProminent)
            Button("Done") { dismiss() }
        }
    }

    private var finished: some View {
        ContentUnavailableView {
            Label("All Done for Now", systemImage: "checkmark.seal")
                .scenarioControl("All Done for Now") {}
        } description: {
            Text(session.reviewedCount == 0
                 ? "Nothing in this set is due. New cards and reviews appear here when they're due."
                 : "You studied \(session.reviewedCount) \(session.reviewedCount == 1 ? "card" : "cards"). Come back when more are due.")
        } actions: {
            Button("Done") { dismiss() }
                .buttonStyle(.glassProminent)
        }
    }
}

/// The current card: its faces, the page to write on, and the bottom bar.
private struct StudyCardView: View {
    let session: StudySession
    let card: Problem

    @State private var facesHeight: CGFloat = 0
    @State private var tool = PageTool.pen
    @State private var canvasController = PageCanvasController()
    @State private var answerController = PageCanvasController()
    /// While on, tapping a line marks it as the answer instead of switching its kind.
    @State private var isMarkingAnswer = false
    @AppStorage(AppSettings.Key.notesShowsDetectedLines) private var showsDetectedLines = true

    var body: some View {
        @Bindable var session = session
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ScrollView {
                    faces
                        .padding()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { facesHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(facesHeight, geometry.size.height * (session.phase == .answer ? 0.6 : 0.45)))

                Divider()
                workArea
                Divider()
                bottomBar
                    .padding()
            }
        }
        .background(Color(.systemGroupedBackground))
    }

    private var faces: some View {
        VStack(spacing: 16) {
            CardSurface {
                CardFaceView(text: card.front, ink: card.frontInk, image: card.frontImage)
            }
            if session.phase == .answer {
                if !card.back.isEmpty || card.backInk != nil {
                    CardSurface {
                        CardFaceView(text: card.back, ink: card.backInk, image: card.backImage)
                    }
                }
                if let check = session.check {
                    AnswerCheckView(check: check, accepted: card.answers.map(\.latex))
                }
            }
        }
        .animation(.default, value: session.phase)
    }

    private var workArea: some View {
        @Bindable var page = session.page
        return VStack(spacing: 0) {
            pageToolbar
            Divider()
            PageCanvasView(drawing: $page.drawing, tool: tool, controller: canvasController,
                           page: page.page, lines: page.lines, showsLines: showsDetectedLines,
                           highlights: answerHighlight,
                           onTapLine: { line, point in
                               if isMarkingAnswer {
                                   session.toggleAnswerMark(line)
                                   isMarkingAnswer = false
                               } else {
                                   page.toggleKind(of: line, at: point, undoManager: canvasController.undoManager)
                               }
                           },
                           onSwitchTool: { tool = tool == .pen ? .eraser : .pen },
                           onVisibleRectChange: { page.visibleRect = $0 })
                // A fresh canvas per card, so no ink carries over.
                .id("page-\(session.cardGeneration)")
                .background(Color(white: 0.86))
                .overlay(alignment: .topLeading) {
                    if let hint = pageHint {
                        Label(hint, systemImage: isMarkingAnswer ? "scope" : "pencil.and.scribble")
                            .font(.callout)
                            .foregroundStyle(isMarkingAnswer ? Color.blue : Color.secondary)
                            .padding(8)
                            .background(.regularMaterial, in: .rect(cornerRadius: 8))
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .disabled(session.phase == .answer)
                .onChange(of: page.drawing) { session.inkDidChange() }
                .task(id: session.cardGeneration) {
                    canvasController.removeAllActions()
                    tool = .pen
                    isMarkingAnswer = false
                    await page.start()
                }
            if let answerPage = session.answerPage {
                Divider()
                answerBox(answerPage)
            }
        }
    }

    /// The marked answer line, drawn blue and titled "Answer".
    private var answerHighlight: [LineHighlight] {
        guard session.answerSource == .selectedLine, let stroke = session.markedAnswerStroke else { return [] }
        return [LineHighlight(stroke: stroke, tint: .systemBlue, title: "Answer")]
    }

    /// What to tell the user on the page, if anything.
    private var pageHint: String? {
        if isMarkingAnswer { return "Tap the line that is your answer." }
        let empty = session.page.drawing.strokes.isEmpty
        guard session.checksAnswer, session.phase == .question else {
            return empty ? "Work it out here" : nil
        }
        switch session.answerSource {
        case .answerBox:
            return empty ? "Work it out here, then write your answer in the box below." : nil
        case .lastLine:
            return empty ? "Work it out here. Your last line is checked as the answer." : nil
        case .selectedLine:
            if empty { return "Work it out here, then tap the target and your answer line." }
            return session.markedAnswerLine == nil ? "Tap the target, then the line that is your answer." : nil
        }
    }

    /// The separate box the answer is written in (`AnswerSource.answerBox`).
    private func answerBox(_ answerPage: NoteEditorModel) -> some View {
        @Bindable var answerPage = answerPage
        return VStack(spacing: 0) {
            HStack {
                Label("Answer", systemImage: "checkmark.rectangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.blue)
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward") { answerController.undo() }
                    .disabled(!answerController.canUndo)
                Button("Clear", systemImage: "trash") {
                    answerPage.clear()
                    answerController.removeAllActions()
                }
                .disabled(answerPage.drawing.strokes.isEmpty)
            }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.borderless)
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.08))
            PageCanvasView(drawing: $answerPage.drawing, tool: .pen, controller: answerController,
                           page: answerPage.page, lines: answerPage.lines, showsLines: showsDetectedLines,
                           onTapLine: { answerPage.toggleKind(of: $0, at: $1, undoManager: answerController.undoManager) },
                           onVisibleRectChange: { answerPage.visibleRect = $0 })
                .id("answer-\(session.cardGeneration)-\(answerPage.canvasID)")
                .frame(height: 170)
                .overlay(Rectangle().stroke(Color.blue.opacity(0.5), lineWidth: 2).allowsHitTesting(false))
                .disabled(session.phase == .answer)
                .onChange(of: answerPage.drawing) { session.inkDidChange() }
                .task(id: session.cardGeneration) {
                    answerController.removeAllActions()
                    await answerPage.start()
                }
        }
    }

    /// Undo, redo, eraser, and pen mode for the page, as in the note editor.
    private var pageToolbar: some View {
        @Bindable var page = session.page
        return HStack(spacing: 12) {
            Button("Undo", systemImage: "arrow.uturn.backward") { canvasController.undo() }
                .disabled(!canvasController.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { canvasController.redo() }
                .disabled(!canvasController.canRedo)
            Toggle(isOn: Binding(get: { tool == .eraser }, set: { tool = $0 ? .eraser : .pen })) {
                Label("Eraser", systemImage: "eraser")
            }
            .toggleStyle(.button)
            if session.checksAnswer && session.answerSource == .selectedLine {
                Toggle(isOn: $isMarkingAnswer) {
                    Label("Mark Answer Line", systemImage: "scope")
                }
                .toggleStyle(.button)
                .disabled(page.lines.isEmpty)
                .scenarioControl("Mark Answer Line", enabled: !page.lines.isEmpty, selected: isMarkingAnswer) {
                    isMarkingAnswer.toggle()
                }
            }
            Spacer()
            if page.isRecognizing {
                ProgressView().controlSize(.small)
            }
            Toggle(isOn: $showsDetectedLines) {
                Label("Line Boxes", systemImage: "rectangle.dashed")
            }
            .toggleStyle(.button)
            Picker("Pen Mode", selection: $page.penMode) {
                ForEach(InkMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .disabled(session.phase == .answer)
    }

    @ViewBuilder
    private var bottomBar: some View {
        switch session.phase {
        case .question:
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let idle = session.isIdle(at: context.date)
                    Label(Duration.seconds(session.activeTime(at: context.date))
                            .formatted(.time(pattern: .minuteSecond)),
                          systemImage: idle ? "pause.circle" : "timer")
                        .monospacedDigit()
                        .foregroundStyle(idle ? .secondary : .primary)
                        .accessibilityLabel(idle ? "Timer paused" : "Time on this card")
                }
                Spacer()
                Button("Show Answer") { session.reveal() }
                    .scenarioControl("Show Answer") { session.reveal() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.space, modifiers: [])
            }
        case .answer:
            RatingBar(outcomes: session.outcomes, suggestion: session.suggestion) { session.rate($0) }
        default:
            EmptyView()
        }
    }
}

/// The four rating buttons, each with when the card would come back.
private struct RatingBar: View {
    let outcomes: [Rating: Scheduler.Outcome]
    let suggestion: Rating?
    let rate: (Rating) -> Void

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Rating.allCases, id: \.self) { rating in
                let label = outcomes[rating]?.interval.label ?? ""
                Button {
                    rate(rating)
                } label: {
                    VStack(spacing: 2) {
                        Text(label)
                            .font(.caption)
                            .monospacedDigit()
                        Text(rating.title)
                            .font(.headline)
                        if rating == suggestion {
                            Text("Suggested")
                                .font(.caption2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .tint(rating.color)
                .buttonStyle(rating == suggestion ? AnyPrimitiveButtonStyle(.glassProminent) : AnyPrimitiveButtonStyle(.glass))
                .controlSize(.large)
                .keyboardShortcut(KeyEquivalent(Character("\(rating.rawValue)")), modifiers: [])
                .scenarioControl("Rate \(rating.title)") { rate(rating) }
                .accessibilityLabel("\(rating.title), again in \(label)")
            }
        }
    }
}

/// What the written answer was read as, and whether it matched.
private struct AnswerCheckView: View {
    let check: StudySession.Check
    let accepted: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch check {
            case .checking:
                Label {
                    Text("Reading your answer…")
                } icon: {
                    ProgressView()
                }
            case .correct(let latex):
                Label("Correct", systemImage: "checkmark.circle.fill")
                    .scenarioControl("Correct") {}
                    .foregroundStyle(.green)
                    .font(.headline)
                LaTeXView(latex: latex, maxHeight: 80)
            case .incorrect(let latex):
                Label("Doesn't match", systemImage: "xmark.circle.fill")
                    .scenarioControl("Doesn't Match") {}
                    .foregroundStyle(.red)
                    .font(.headline)
                Text("Read as:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                LaTeXView(latex: latex, maxHeight: 80)
                Text("Accepted: \(accepted.joined(separator: ",  "))")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                Text("If your writing was misread, rate the card yourself.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .notAnswered:
                Label("No answer written", systemImage: "pencil.slash")
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Label("Couldn't read your answer: \(message)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 16))
    }
}

/// New, learning, and review counts, colored as on the set list; the current card's
/// kind is underlined.
struct StudyCountsView: View {
    let counts: StudyQueue.Counts
    var current: CardSchedule.Phase? = nil

    var body: some View {
        HStack(spacing: 10) {
            count(counts.new, .blue, isCurrent: current == .new)
            count(counts.learning, .red, isCurrent: current == .learning || current == .relearning)
            count(counts.review, .green, isCurrent: current == .review)
        }
        .font(.headline.monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(counts.new) new, \(counts.learning) learning, \(counts.review) to review")
    }

    private func count(_ value: Int, _ color: Color, isCurrent: Bool) -> some View {
        Text("\(value)")
            .foregroundStyle(value == 0 ? Color.secondary : color)
            .underline(isCurrent)
    }
}

extension Rating {
    var color: Color {
        switch self {
        case .again: .red
        case .hard: .orange
        case .good: .green
        case .easy: .blue
        }
    }
}

/// Type-erases a button style, to choose one at run time.
struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView

    init<Style: PrimitiveButtonStyle>(_ style: Style) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}
