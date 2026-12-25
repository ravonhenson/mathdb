#if DEBUG
import Foundation
import MathDBCore
import SwiftData
import SwiftUI

/// Scripted study sessions for testing on device without an Apple Pencil.
///
/// Launch with `-uiScenario <name>` (see `tools/run_scenarios.sh`). The app opens an
/// in-memory store (your data is untouched), makes a one-card set, writes fixture ink
/// (`TestInk`) on the page and in the answer box, marks a line if asked, taps Show
/// Answer, and prints to the console:
///
///     SCENARIO RESULT <name> PASS|FAIL expected=<…> got=<…>
///     SCENARIO SCREENSHOT <name>      (the screen is ready to capture)
///
/// then quits a few seconds later.
enum StudyScenario: String, CaseIterable {
    case boxCorrect = "box-correct"
    case boxBare = "box-bare"
    case boxWrong = "box-wrong"
    case boxEmpty = "box-empty"
    case lastCorrect = "last-correct"
    case lastWrong = "last-wrong"
    case lastChain = "last-chain"
    case lastChainWrong = "last-chain-wrong"
    case selectCorrect = "select-correct"
    case selectNone = "select-none"

    enum Outcome: String {
        case correct, incorrect, notAnswered = "not-answered"
    }

    struct Script {
        var source: AnswerSource
        var front: String
        var accepted: [String]
        var page: [String]
        var answerBox: [String] = []
        /// The page line (in reading order) to mark as the answer.
        var markLine: Int? = nil
        var expect: Outcome
    }

    var script: Script {
        let derivative = "Differentiate $f(x) = x^3$."
        let solve = "Solve for $x$: $2x = 8$."
        switch self {
        case .boxCorrect:
            return Script(source: .answerBox, front: derivative, accepted: ["3x^2"],
                          page: ["f(x)=x^3"], answerBox: ["f'(x)=3x^2"], expect: .correct)
        case .boxBare:
            return Script(source: .answerBox, front: derivative, accepted: ["3x^2"],
                          page: ["f(x)=x^3"], answerBox: ["3x^2"], expect: .correct)
        case .boxWrong:
            return Script(source: .answerBox, front: derivative, accepted: ["3x^2"],
                          page: ["f(x)=x^3"], answerBox: ["3x"], expect: .incorrect)
        case .boxEmpty:
            return Script(source: .answerBox, front: derivative, accepted: ["3x^2"],
                          page: ["f(x)=x^3", "f'(x)=3x^2"], expect: .notAnswered)
        case .lastCorrect:
            return Script(source: .lastLine, front: derivative, accepted: ["3x^2"],
                          page: ["f(x)=x^3", "f'(x)=3x^2"], expect: .correct)
        case .lastWrong:
            return Script(source: .lastLine, front: derivative, accepted: ["3x^2"],
                          page: ["f'(x)=3x^2", "3x"], expect: .incorrect)
        case .lastChain:
            return Script(source: .lastLine, front: solve, accepted: ["4"],
                          page: ["2x=8", "x=4"], expect: .correct)
        case .lastChainWrong:
            return Script(source: .lastLine, front: solve, accepted: ["4"],
                          page: ["2x=8", "x=5"], expect: .incorrect)
        case .selectCorrect:
            return Script(source: .selectedLine, front: derivative, accepted: ["3x^2"],
                          page: ["f'(x)=3x^2", "3x"], markLine: 0, expect: .correct)
        case .selectNone:
            return Script(source: .selectedLine, front: derivative, accepted: ["3x^2"],
                          page: ["f'(x)=3x^2"], expect: .notAnswered)
        }
    }

    /// The scenario named by `-uiScenario`, if the app was launched with one.
    static var launched: StudyScenario? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-uiScenario"), index + 1 < arguments.count else { return nil }
        let name = arguments[index + 1]
        guard name != NoteCardScenarioHost.name, UIScenario(rawValue: name) == nil else { return nil }
        guard let scenario = StudyScenario(rawValue: name) else {
            print("SCENARIO ERROR unknown scenario \(name); known: \(allCases.map(\.rawValue).joined(separator: " "))")
            return nil
        }
        return scenario
    }
}

/// Runs one scenario: the study screen, driven by a script instead of a Pencil.
struct StudyScenarioHost: View {
    let scenario: StudyScenario
    @State private var container: ModelContainer?
    @State private var session: StudySession?

    var body: some View {
        Group {
            if let session, let container {
                StudyView(session: session, context: container.mainContext)
                    .modelContainer(container)
            } else {
                ProgressView("Preparing \(scenario.rawValue)…")
            }
        }
        .task { await run() }
    }

    private func run() async {
        let script = scenario.script
        do {
            let container = try ModelContainer(for: Schema(versionedSchema: MathDBSchemaV1.self),
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = container.mainContext
            let set = ProblemSet(title: "Scenario: \(scenario.rawValue)")
            context.insert(set)
            let card = Problem(front: script.front, back: "", answers: script.accepted.map { AcceptedAnswer(latex: $0) },
                               sortIndex: 0)
            card.set = set
            context.insert(card)
            try context.save()

            let session = StudySession(set: set, context: context, answerSource: script.source)
            // Write before the canvases exist, so they open showing the ink.
            session.page.drawing = TestInk.drawing(script.page)
            if !script.answerBox.isEmpty {
                if let box = session.answerPage {
                    box.drawing = TestInk.drawing(script.answerBox, top: 70)
                } else {
                    print("SCENARIO ERROR \(scenario.rawValue) has no answer box")
                }
            }
            if let index = script.markLine {
                let lines = session.page.lines
                if lines.indices.contains(index) {
                    session.toggleAnswerMark(lines[index])
                } else {
                    print("SCENARIO ERROR \(scenario.rawValue) page has \(lines.count) lines, can't mark \(index)")
                }
            }
            print("SCENARIO LINES \(scenario.rawValue) page=\(session.page.lines.count) box=\(session.answerPage?.lines.count ?? -1) marked=\(session.markedAnswerLine.map { "\($0.id)" } ?? "none")")
            self.container = container
            self.session = session

            // Let the page show and read its lines, as it would while writing.
            try await Task.sleep(for: .seconds(3))
            session.reveal()
            let deadline = Date.now.addingTimeInterval(30)
            while session.check == .checking, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(200))
            }
            report(script.expect, session.check)
            try await Task.sleep(for: .seconds(1.5))
            print("SCENARIO SCREENSHOT \(scenario.rawValue)")
            try await Task.sleep(for: .seconds(6))
            exit(0)
        } catch {
            print("SCENARIO RESULT \(scenario.rawValue) FAIL expected=\(script.expect.rawValue) got=error(\(error))")
            exit(1)
        }
    }

    private func report(_ expected: StudyScenario.Outcome, _ check: StudySession.Check?) {
        let got: String
        let outcome: StudyScenario.Outcome?
        switch check {
        case .correct(let latex): got = "correct(\(latex))"; outcome = .correct
        case .incorrect(let latex): got = "incorrect(\(latex))"; outcome = .incorrect
        case .notAnswered: got = "not-answered"; outcome = .notAnswered
        case .checking: got = "still-checking"; outcome = nil
        case .failed(let message): got = "failed(\(message))"; outcome = nil
        case nil: got = "no-check"; outcome = nil
        }
        let verdict = outcome == expected ? "PASS" : "FAIL"
        print("SCENARIO RESULT \(scenario.rawValue) \(verdict) expected=\(expected.rawValue) got=\(got)")
    }
}
#endif

#if DEBUG
/// Making a card from a note's lines (`-uiScenario note-to-card`): a note with two
/// handwritten lines, the first picked for the front and the second for the back, then
/// Add. Checks the stored card's text, ink, and link back to the note.
struct NoteCardScenarioHost: View {
    static let name = "note-to-card"

    static var isLaunched: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-uiScenario"), index + 1 < arguments.count else { return false }
        return arguments[index + 1] == name
    }

    @State private var container: ModelContainer?
    @State private var page: NoteEditorModel?
    @State private var maker = NoteCardMaker()
    @State private var controller = PageCanvasController()

    var body: some View {
        Group {
            if let container, let page {
                PageCanvasView(drawing: .constant(page.drawing), controller: controller, page: page.page,
                               lines: page.lines, highlights: maker.highlights(on: page))
                    .background(Color(white: 0.86))
                    .overlay(alignment: .bottom) {
                        CardTray(maker: maker, page: page) {}
                            .padding()
                    }
                    .modelContainer(container)
            } else {
                ProgressView("Preparing \(Self.name)…")
            }
        }
        .task { await run() }
    }

    private func run() async {
        let name = Self.name
        func fail(_ reason: String) -> Never {
            print("SCENARIO RESULT \(name) FAIL \(reason)")
            exit(1)
        }
        do {
            let container = try ModelContainer(for: Schema(versionedSchema: MathDBSchemaV1.self),
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = container.mainContext
            let note = Note(title: "Derivatives", drawing: TestInk.drawing(["f(x)=x^3", "f'(x)=3x^2"]))
            context.insert(note)
            try context.save()
            let page = NoteEditorModel(note: note)
            self.container = container
            self.page = page
            await page.start()

            let deadline = Date.now.addingTimeInterval(30)
            while page.lines.contains(where: \.isPending), Date.now < deadline {
                try await Task.sleep(for: .milliseconds(200))
            }
            print("SCENARIO LINES \(name) lines=\(page.lines.count) readings=\(page.lines.map { $0.readingText ?? "pending" })")
            guard page.lines.count == 2 else { fail("expected 2 lines, got \(page.lines.count)") }

            maker.setID = nil
            maker.toggle(page.lines[0], on: page)
            maker.target = .back
            maker.toggle(page.lines[1], on: page)
            let highlighted = maker.highlights(on: page).count
            try await Task.sleep(for: .seconds(2))
            print("SCENARIO SCREENSHOT \(name)")
            try await Task.sleep(for: .seconds(4))

            try maker.addCard(from: page, sets: [], context: context)
            let cards = try context.fetch(FetchDescriptor<Problem>())
            guard cards.count == 1, let card = cards.first else { fail("expected 1 card, got \(cards.count)") }
            var problems: [String] = []
            if highlighted != 2 { problems.append("highlights=\(highlighted)") }
            if card.front != "$$f(x)=x^{3}$$" { problems.append("front=\(card.front)") }
            if !card.back.contains("3x^{2}") { problems.append("back=\(card.back)") }
            if card.frontInk == nil || card.backInk == nil { problems.append("ink missing") }
            if card.sourceNoteID != note.id { problems.append("sourceNoteID") }
            if card.sourceLineKeys?.count != 2 { problems.append("lineKeys=\(card.sourceLineKeys?.count ?? 0)") }
            if card.set?.title != "Derivatives" { problems.append("set=\(card.set?.title ?? "none")") }
            if !maker.draft(on: page).isEmpty { problems.append("selection not cleared") }
            if maker.highlights(on: page).filter({ $0.badge != nil }).count != 2 { problems.append("used-line badges") }
            let summary = "front=\(card.front) back=\(card.back)"
            if problems.isEmpty {
                print("SCENARIO RESULT \(name) PASS expected=card got=\(summary)")
            } else {
                print("SCENARIO RESULT \(name) FAIL expected=card got=\(summary) problems=\(problems.joined(separator: ","))")
            }
            try await Task.sleep(for: .seconds(2))
            exit(0)
        } catch {
            fail("error \(error)")
        }
    }
}
#endif
