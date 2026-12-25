#if DEBUG
import Foundation
import MathDBCore
import PDFKit
import PencilKit
import SwiftData
import SwiftUI

/// End-to-end scenarios on the real app (tabs, note editor, card mode, sets, study),
/// driven through accessibility and the canvas's tap handling (`ScenarioDriver`).
/// Each runs on a fresh in-memory store, so your notes and sets are untouched.
///
/// Launch with `-uiScenario <name>`; `tools/run_scenarios.sh` runs them all.
enum UIScenario: String, CaseIterable {
    case notesTapToggles = "notes-tap-toggles"
    case cardEnterExit = "card-enter-exit"
    case cardTapKeepsKind = "card-tap-keeps-kind"
    case cardFaces = "card-faces"
    case cardAdd = "card-add"
    case cardExistingSet = "card-existing-set"
    case cardNoHandwriting = "card-no-handwriting"
    case cardAddDisabled = "card-add-disabled"
    case cardWriting = "card-writing"
    case cardUndo = "card-undo"
    case cardOpenNote = "card-open-note"
    case cardOpenDeletedNote = "card-open-deleted-note"
    case cardStudy = "card-study"
    case boxWholeLine = "box-whole-line"
    case boxPartOfLine = "box-part-of-line"
    case boxTwoLines = "box-two-lines"
    case boxRemove = "box-remove"
    case boxMixTools = "box-mix-tools"
    case boxLeave = "box-leave"
    case studyTapTogglesKind = "study-tap-toggles-kind"
    case studyMarkKeepsKind = "study-mark-keeps-kind"
    case samplesOffSavesNothing = "samples-off-saves-nothing"
    case samplesConsentCancel = "samples-consent-cancel"
    case samplesFix = "samples-fix"
    case samplesConfirm = "samples-confirm"
    case samplesStudyCorrect = "samples-study-correct"
    case samplesStudyWrong = "samples-study-wrong"
    case samplesTurnOff = "samples-turn-off"
    case samplesDelete = "samples-delete"
    case samplesExport = "samples-export"
    case pdfImport = "pdf-import"
    case pdfPages = "pdf-pages"
    case pdfSearch = "pdf-search"
    case pdfRenameDelete = "pdf-rename-delete"
    case pdfInk = "pdf-ink"
    case pdfNoteBox = "pdf-note-box"
    case pdfNoteSelection = "pdf-note-selection"
    case pdfNoteTap = "pdf-note-tap"
    case pdfNotesView = "pdf-notes-view"
    case pdfCardStudy = "pdf-card-study"
    case pdfWriteMath = "pdf-write-math"

    /// Scenarios that start with "Save Handwriting Samples" already on.
    var startsWithSamplesOn: Bool {
        switch self {
        case .samplesFix, .samplesConfirm, .samplesStudyCorrect, .samplesStudyWrong, .samplesTurnOff,
             .samplesDelete, .samplesExport: true
        default: false
        }
    }

    static var launched: UIScenario? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-uiScenario"), index + 1 < arguments.count else { return nil }
        return UIScenario(rawValue: arguments[index + 1])
    }
}

// MARK: - Fixtures

/// One line of a seeded note: fixture ink, the mode its strokes get, and optionally a
/// second fixture after it on the same line (a word then math makes a mixed line).
struct SeedLine {
    var ink: String
    var mode: InkMode = .auto
    var then: (ink: String, mode: InkMode)? = nil
}

@MainActor
enum Seed {
    static let derivatives = [SeedLine(ink: "f(x)=x^3"), SeedLine(ink: "f'(x)=3x^2")]

    /// A note with the lines written one per row, the first baseline at `top`.
    static func note(_ title: String, _ lines: [SeedLine], top: CGFloat = 110, into context: ModelContext,
                     updated: Date = .now) -> Note {
        var drawing = PKDrawing()
        var modes: [StrokeID: InkMode] = [:]
        for (row, line) in lines.enumerated() {
            let y = top + CGFloat(row) * 90
            let first = TestInk.drawing([line.ink], top: y)
            for stroke in first.strokes { modes[StrokeID(stroke)] = line.mode }
            drawing.append(first)
            if let then = line.then {
                let second = TestInk.drawing([then.ink], top: y, x: TestInk.width(of: line.ink) + 28)
                for stroke in second.strokes { modes[StrokeID(stroke)] = then.mode }
                drawing.append(second)
            }
        }
        let note = Note(title: title, drawing: drawing)
        note.strokeModes = modes
        note.updatedAt = updated
        context.insert(note)
        return note
    }

    static func container() throws -> ModelContainer {
        try ModelContainer(for: Schema(versionedSchema: MathDBSchemaV1.self),
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
}

// MARK: - Host

/// Shows the real app on a scenario's store and runs the scenario's script.
struct UIScenarioHost: View {
    let scenario: UIScenario
    @State private var root: AnyView?

    var body: some View {
        Group {
            if let root { root } else { ProgressView("Preparing \(scenario.rawValue)…") }
        }
        .task { await run() }
    }

    private func run() async {
        let driver = ScenarioDriver(name: scenario.rawValue)
        ScenarioDriver.enableAccessibilityAutomation()
        ScenarioControls.isActive = true
        do {
            let container = try Seed.container()
            let script = try UIScripts(scenario: scenario, container: container, driver: driver)
            root = script.root
            try? await Task.sleep(for: .seconds(1.5))
            await script.run()
        } catch {
            driver.check(false, "setup: \(error)")
        }
        await driver.finish()
    }
}

// MARK: - Scripts

@MainActor
struct UIScripts {
    let scenario: UIScenario
    let container: ModelContainer
    let d: ScenarioDriver
    let root: AnyView
    private var context: ModelContext { container.mainContext }

    init(scenario: UIScenario, container: ModelContainer, driver: ScenarioDriver) throws {
        self.scenario = scenario
        self.container = container
        d = driver
        let context = container.mainContext
        UserDefaults.standard.removeObject(forKey: "cards.lastSetID")
        // Samples go to a scratch folder and setting, never the user's.
        let suite = "scenario.samples"
        UserDefaults().removePersistentDomain(forName: suite)
        HandwritingSamples.defaults = UserDefaults(suiteName: suite)!
        HandwritingSamples.defaults.set(scenario.startsWithSamplesOn, forKey: HandwritingSamples.Key.enabled)
        HandwritingSamples.directory = FileManager.default.temporaryDirectory
            .appending(path: "scenario-samples-\(UUID().uuidString)", directoryHint: .isDirectory)
        PDFStore.directory = FileManager.default.temporaryDirectory
            .appending(path: "scenario-pdfs-\(UUID().uuidString)", directoryHint: .isDirectory)

        switch scenario {
        case .pdfCardStudy:
            let pdf = try TestPDF.importPDF(title: "Calculus", into: context)
            let note = TestPDF.note(on: pdf, page: 1, rect: TestPDF.equationRect.insetBy(dx: -8, dy: -8),
                                    selection: false, text: "a quadratic", into: context)
            let set = ProblemSet(title: "PDF cards")
            context.insert(set)
            try PDFStore.makeCards(from: [note], in: set, swapped: false, context: context)
            let session = StudySession(set: set, context: context)
            root = AnyView(StudyView(session: session, context: context).modelContainer(container))
        case .samplesStudyCorrect, .samplesStudyWrong:
            let set = ProblemSet(title: "Study samples")
            context.insert(set)
            let card = Problem(front: "Differentiate $f(x) = x^3$.", answers: [AcceptedAnswer(latex: "3x^2")], sortIndex: 0)
            card.set = set
            context.insert(card)
            try context.save()
            let session = StudySession(set: set, context: context, answerSource: .lastLine)
            session.page.drawing = TestInk.drawing(["f(x)=x^3", scenario == .samplesStudyCorrect ? "3x^2" : "x=4"])
            root = AnyView(StudyView(session: session, context: context).modelContainer(container))
        case .studyTapTogglesKind, .studyMarkKeepsKind:
            let set = ProblemSet(title: "Study taps")
            context.insert(set)
            let card = Problem(front: "Differentiate $f(x) = x^3$.", answers: [AcceptedAnswer(latex: "3x^2")], sortIndex: 0)
            card.set = set
            context.insert(card)
            try context.save()
            let source: AnswerSource = scenario == .studyMarkKeepsKind ? .selectedLine : .lastLine
            let session = StudySession(set: set, context: context, answerSource: source)
            session.page.drawing = TestInk.drawing(scenario == .studyMarkKeepsKind ? ["f'(x)=3x^2", "3x"]
                                                                                  : ["f(x)=x^3", "x=4"])
            root = AnyView(StudyView(session: session, context: context).modelContainer(container))
        default:
            Self.seed(scenario, context: context)
            try context.save()
            root = AnyView(ContentView().modelContainer(container))
        }
    }

    private static func seed(_ scenario: UIScenario, context: ModelContext) {
        switch scenario {
        case .boxWholeLine, .boxTwoLines, .boxRemove, .boxMixTools, .boxLeave:
            _ = Seed.note("Derivatives", Seed.derivatives, into: context)
        case .boxPartOfLine:
            _ = Seed.note("Mixed", [SeedLine(ink: "Let", mode: .text, then: (ink: "x=4", mode: .math))], into: context)
        case .notesTapToggles:
            _ = Seed.note("Taps", [SeedLine(ink: "f(x)=x^3"), SeedLine(ink: "slope", mode: .text)], into: context)
        case .cardEnterExit, .cardNoHandwriting, .cardStudy:
            _ = Seed.note("Derivatives", Seed.derivatives, into: context)
        case .cardTapKeepsKind:
            _ = Seed.note("Kinds", [
                SeedLine(ink: "f(x)=x^3"),
                SeedLine(ink: "slope", mode: .text),
                SeedLine(ink: "Let", mode: .text, then: (ink: "x=4", mode: .math)),
            ], into: context)
        case .cardFaces, .cardAddDisabled:
            _ = Seed.note("Derivatives", Seed.derivatives + [SeedLine(ink: "x=4")], into: context)
        case .cardAdd:
            _ = Seed.note("Derivatives", Seed.derivatives + [SeedLine(ink: "2x=8"), SeedLine(ink: "x=4")], into: context)
        case .cardExistingSet:
            _ = Seed.note("Derivatives", Seed.derivatives + [SeedLine(ink: "x=4")], into: context)
            let set = ProblemSet(title: "Calculus")
            context.insert(set)
            let card = Problem(front: "Existing card", sortIndex: 0)
            card.set = set
            context.insert(card)
        case .cardWriting, .cardUndo:
            _ = Seed.note("Writing", [SeedLine(ink: "f(x)=x^3"), SeedLine(ink: "x=4")], top: 290, into: context)
        case .cardOpenNote, .cardOpenDeletedNote:
            let source = Seed.note("Derivatives", Seed.derivatives, into: context, updated: .now.addingTimeInterval(-3600))
            _ = Seed.note("Other", [SeedLine(ink: "2x=8")], into: context, updated: .now)
            let set = ProblemSet(title: "Calculus")
            context.insert(set)
            let card = Problem(front: "$$f(x)=x^{3}$$", back: "$$f'(x)=3x^{2}$$", sortIndex: 0)
            card.sourceNoteID = scenario == .cardOpenNote ? source.id : UUID()
            card.set = set
            context.insert(card)
        case .studyTapTogglesKind, .studyMarkKeepsKind, .samplesStudyCorrect, .samplesStudyWrong:
            break
        case .samplesOffSavesNothing:
            _ = Seed.note("Fixes", Seed.derivatives + [SeedLine(ink: "Let", mode: .text, then: (ink: "x=4", mode: .math))],
                          into: context)
        case .samplesConsentCancel, .samplesFix, .samplesConfirm, .samplesTurnOff, .samplesDelete, .samplesExport:
            _ = Seed.note("Derivatives", Seed.derivatives, into: context)
        case .pdfImport, .pdfCardStudy:
            break
        case .pdfPages, .pdfSearch, .pdfInk, .pdfNoteBox, .pdfNoteSelection, .pdfWriteMath:
            _ = try? TestPDF.importPDF(title: "Calculus", into: context)
        case .pdfRenameDelete, .pdfNoteTap:
            if let pdf = try? TestPDF.importPDF(title: "Calculus", into: context) {
                TestPDF.note(on: pdf, page: 0, rect: TestPDF.definitionRect.insetBy(dx: -6, dy: -6), selection: false,
                             text: "limits intro", into: context)
            }
        case .pdfNotesView:
            if let a = try? TestPDF.importPDF(title: "Calculus", into: context) {
                TestPDF.note(on: a, page: 0, rect: TestPDF.definitionRect.insetBy(dx: -4, dy: -4), selection: true,
                             text: "def of limit", into: context)
                TestPDF.note(on: a, page: 1, rect: TestPDF.equationRect.insetBy(dx: -8, dy: -8), selection: false,
                             text: "", into: context)
                TestPDF.note(on: a, page: 2, rect: TestPDF.searchRect.insetBy(dx: -4, dy: -4), selection: true,
                             text: "sum rule", into: context)
            }
            if let b = try? TestPDF.importPDF(title: "Physics", into: context) {
                TestPDF.note(on: b, page: 0, rect: TestPDF.definitionRect.insetBy(dx: -4, dy: -4), selection: true,
                             text: "physics note", into: context)
            }
        }
    }

    func run() async {
        switch scenario {
        case .notesTapToggles: await notesTapToggles()
        case .cardEnterExit: await cardEnterExit()
        case .cardTapKeepsKind: await cardTapKeepsKind()
        case .cardFaces: await cardFaces()
        case .cardAdd: await cardAdd()
        case .cardExistingSet: await cardExistingSet()
        case .cardNoHandwriting: await cardNoHandwriting()
        case .cardAddDisabled: await cardAddDisabled()
        case .cardWriting: await cardWriting()
        case .cardUndo: await cardUndo()
        case .cardOpenNote: await cardOpenNote(deleted: false)
        case .cardOpenDeletedNote: await cardOpenNote(deleted: true)
        case .cardStudy: await cardStudy()
        case .boxWholeLine: await boxWholeLine()
        case .boxPartOfLine: await boxPartOfLine()
        case .boxTwoLines: await boxTwoLines()
        case .boxRemove: await boxRemove()
        case .boxMixTools: await boxMixTools()
        case .boxLeave: await boxLeave()
        case .studyTapTogglesKind: await studyTapTogglesKind()
        case .studyMarkKeepsKind: await studyMarkKeepsKind()
        case .samplesOffSavesNothing: await samplesOffSavesNothing()
        case .samplesConsentCancel: await samplesConsentCancel()
        case .samplesFix: await samplesFix()
        case .samplesConfirm: await samplesConfirm()
        case .samplesStudyCorrect: await samplesStudy(correct: true)
        case .samplesStudyWrong: await samplesStudy(correct: false)
        case .samplesTurnOff: await samplesTurnOff()
        case .samplesDelete: await samplesDelete()
        case .samplesExport: await samplesExport()
        case .pdfImport: await pdfImport()
        case .pdfPages: await pdfPages()
        case .pdfSearch: await pdfSearch()
        case .pdfRenameDelete: await pdfRenameDelete()
        case .pdfInk: await pdfInk()
        case .pdfNoteBox: await pdfNoteBox()
        case .pdfNoteSelection: await pdfNoteSelection()
        case .pdfNoteTap: await pdfNoteTap()
        case .pdfNotesView: await pdfNotesView()
        case .pdfCardStudy: await pdfCardStudy()
        case .pdfWriteMath: await pdfWriteMath()
        }
    }

    // MARK: Helpers

    /// Opens the Notes tab and waits for the open note's lines to be read.
    private func openNotes(lines count: Int) async {
        if d.exists("Notes") { await d.press("Notes") }
        let shown = await d.wait(15) { d.lines.count == count }
        d.check(shown, "note shows \(count) lines (got \(d.lines.count))")
        let read = await d.waitForReadings()
        d.check(read, "all lines read: \(d.lines.map { $0.readingText ?? "pending" })")
    }

    private func enterCardMode() async {
        await d.press("Make Cards")
        let open = await d.wait(5) { d.exists("Add Card") }
        d.check(open, "card tray is open")
    }

    private var cards: [Problem] {
        (try? context.fetch(FetchDescriptor<Problem>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
    }

    private var sets: [ProblemSet] {
        (try? context.fetch(FetchDescriptor<ProblemSet>())) ?? []
    }

    private func titles() -> [String] { d.highlightTitles() }

    // MARK: Notes

    private func notesTapToggles() async {
        await openNotes(lines: 2)
        let before = d.kinds()
        await d.snap("before")
        await d.tapLine(0)
        let changed = await d.wait(8) { d.kinds().first != before.first }
        d.check(changed, "tapping a line outside card mode switches its kind (\(before[0]) → \(d.kinds().first ?? "?"))")
        await d.tapLine(1)
        let changedText = await d.wait(8) { d.kinds().count > 1 && d.kinds()[1] != before[1] }
        d.check(changedText, "tapping a text line switches it (\(before[1]) → \(d.kinds()[safe: 1] ?? "?"))")
        await d.snap("switched")
        await d.press("Undo")
        let undone = await d.wait(8) { d.kinds()[safe: 1] == before[1] }
        d.check(undone, "Undo switches the last line back (\(d.kinds()[safe: 1] ?? "?"))")
    }

    // MARK: Card mode

    private func cardEnterExit() async {
        await openNotes(lines: 2)
        await enterCardMode()
        await d.snap("card mode")
        await d.press("Done")
        let closed = await d.wait(5) { !d.exists("Add Card") }
        d.check(closed, "Done closes the tray")
        d.check(titles().allSatisfy { $0 == "-" }, "no highlights after leaving: \(titles())")
        d.check(d.boxColors() == ["purple", "purple"], "kind colors come back after leaving: \(d.boxColors())")
        await enterCardMode()
        await d.tapLine(0)
        d.check(titles().first == "Front", "line picked before leaving: \(titles())")
        await d.press("Make Cards")
        let closedByToggle = await d.wait(5) { !d.exists("Add Card") }
        d.check(closedByToggle, "the toolbar button also leaves card mode")
        d.check(titles().allSatisfy { $0 == "-" }, "selection gone after leaving: \(titles())")
        let before = d.kinds()
        await d.tapLine(0)
        let switched = await d.wait(8) { d.kinds().first != before.first }
        d.check(switched, "after leaving, a tap switches math/text again")
    }

    private func cardTapKeepsKind() async {
        await openNotes(lines: 3)
        let kinds = d.kinds()
        let readings = d.lines.map { $0.readingText ?? "" }
        d.step("kinds \(kinds) readings \(readings)")
        d.check(kinds[safe: 0]?.hasSuffix("math") == true, "line 1 reads as math: \(kinds[safe: 0] ?? "?")")
        d.check(kinds[safe: 1]?.hasSuffix("text") == true, "line 2 reads as text: \(kinds[safe: 1] ?? "?")")
        d.check(kinds[safe: 2]?.hasSuffix("mixed") == true, "line 3 reads as mixed: \(kinds[safe: 2] ?? "?")")
        d.check(d.boxColors() == ["purple", "green", "green"], "outside card mode boxes show kinds: \(d.boxColors())")
        await enterCardMode()
        d.check(d.boxColors() == ["gray", "gray", "gray"], "in card mode unpicked boxes are gray: \(d.boxColors())")
        for index in 0..<3 {
            await d.tapLine(index)
            await d.pause(1.5)   // a kind switch would start a new reading
            d.check(d.kinds() == kinds, "tap on line \(index + 1) keeps every kind: \(d.kinds())")
            d.check(d.lines.map { $0.readingText ?? "" } == readings, "tap on line \(index + 1) keeps readings")
            d.check(titles()[safe: index] == "Front", "tap on line \(index + 1) picks it: \(titles())")
            d.check(d.boxColors()[safe: index] == "blue", "picked line is blue: \(d.boxColors())")
            d.check(!d.boxColors().contains { $0 == "green" || $0 == "purple" },
                    "no box shows a kind color in card mode: \(d.boxColors())")
            if index == 0 { await d.snap("picked") }
            await d.tapLine(index)
            await d.pause(1.5)
            d.check(d.kinds() == kinds, "second tap on line \(index + 1) keeps every kind: \(d.kinds())")
            d.check(titles()[safe: index] == "-", "second tap unpicks line \(index + 1): \(titles())")
        }
        // A tap on the inline math of the mixed line, which outside card mode switches only that run.
        if case .recognized(let runs)? = d.lines[safe: 2]?.status, let math = runs.first(where: { $0.kind == .math }),
           let canvas = d.canvas {
            canvas.debugTap(at: CGPoint(x: math.bounds.midX, y: math.bounds.midY))
            await d.pause(1.5)
            d.check(d.kinds() == kinds, "tap on inline math keeps kinds: \(d.kinds())")
            d.check(titles()[safe: 2] == "Front", "tap on inline math picks the whole line: \(titles())")
        } else {
            d.check(false, "line 3 has an inline math run to tap")
        }
        await d.snap("after taps")
    }

    private func cardFaces() async {
        await openNotes(lines: 3)
        await enterCardMode()
        d.check(d.isSelected("Front face") == true, "Front is the target at first")
        await d.tapLine(0)
        await d.press("Back face")
        d.check(d.isSelected("Back face") == true, "tapping the Back preview makes Back the target")
        await d.tapLine(1)
        d.check(titles() == ["Front", "Back", "-"], "line 1 front, line 2 back: \(titles())")
        d.check(d.boxColors() == ["blue", "pink", "gray"], "Front blue, Back pink, rest gray: \(d.boxColors())")
        await d.tapLine(0)
        d.check(titles() == ["-", "Back", "-"], "tapping a front line while Back is the target removes it: \(titles())")
        await d.tapLine(0)
        d.check(titles() == ["Back", "Back", "-"], "tapping it again adds it to Back: \(titles())")
        await d.press("Front")
        d.check(d.isSelected("Front face") == true, "the segmented control switches to Front")
        await d.tapLine(2)
        d.check(titles() == ["Back", "Back", "Front"], "line 3 to Front: \(titles())")
        d.canvas?.debugPencilDoubleTap()
        await d.pause()
        d.check(d.isSelected("Back face") == true, "Pencil double-tap switches to Back")
        d.canvas?.debugPencilDoubleTap()
        await d.pause()
        d.check(d.isSelected("Front face") == true, "Pencil double-tap switches back to Front")
        await d.snap("faces")
        await d.press("Add Card")
        guard let card = cards.first else { return d.check(false, "a card was added") }
        d.check(card.front == "$$x=4$$", "front is line 3: \(card.front)")
        d.check(card.back == "$$f(x)=x^{3}$$\n$$f^{\\prime}(x)=3x^{2}$$", "back is lines 1-2 in page order: \(card.back)")
    }

    private func cardAdd() async {
        await openNotes(lines: 4)
        await enterCardMode()
        await d.tapLine(0)
        await d.press("Back face")
        await d.tapLine(1)
        await d.snap("first card")
        await d.press("Add Card")
        d.check(cards.count == 1, "one card after Add (got \(cards.count))")
        if let card = cards.first {
            d.check(card.set?.title == "Derivatives", "no set chosen: a new set named after the note (\(card.set?.title ?? "none"))")
            d.check(card.sortIndex == 0, "first card sort index 0")
            d.check(card.front == "$$f(x)=x^{3}$$", "front text: \(card.front)")
            d.check(card.back == "$$f^{\\prime}(x)=3x^{2}$$", "back text: \(card.back)")
            d.check(card.textFormat == 1, "stored as card text")
            let front = card.frontInk.flatMap { try? PKDrawing(data: $0) }
            d.check(front?.strokes.isEmpty == false, "front handwriting kept")
            if let bounds = front?.bounds {
                d.check(abs(bounds.minX - 8) < 1.5 && abs(bounds.minY - 8) < 1.5, "front ink moved to the corner: \(bounds.origin)")
            }
            d.check(card.backInk != nil, "back handwriting kept")
            d.check(card.sourceNoteID != nil, "linked to the note")
            d.check(card.sourceLineKeys?.count == 2, "two source lines recorded")
        }
        d.check(titles() == ["▣ card", "▣ card", "-", "-"], "selection cleared, used lines marked: \(titles())")
        d.check(d.isSelected("Front face") == true, "target back to Front for the next card")
        await d.tapLine(2)
        await d.press("Back face")
        await d.tapLine(3)
        await d.press("Add Card")
        d.check(cards.count == 2, "two cards (got \(cards.count))")
        d.check(sets.count == 1, "second card goes to the same set (sets: \(sets.map(\.title)))")
        d.check(cards.map(\.sortIndex) == [0, 1], "sort order 0, 1: \(cards.map(\.sortIndex))")
        d.check(UserDefaults.standard.string(forKey: "cards.lastSetID") == sets.first?.id.uuidString, "the set is remembered")
        await d.press("Done")
        await enterCardMode()
        let marked = await d.wait(5) { titles() == ["▣ card", "▣ card", "▣ card", "▣ card"] }
        d.check(marked, "badges come back from the store when card mode reopens: \(titles())")
        await d.snap("badges")
    }

    private func cardExistingSet() async {
        guard let calculus = sets.first(where: { $0.title == "Calculus" }) else { return d.check(false, "seeded set") }
        UserDefaults.standard.set(calculus.id.uuidString, forKey: "cards.lastSetID")
        await openNotes(lines: 3)
        await enterCardMode()
        d.check(d.exists("Set", exact: false), "set picker shown")
        await d.tapLine(0)
        await d.press("Add Card")
        let added = cards.first { $0.front == "$$f(x)=x^{3}$$" }
        d.check(added?.set?.id == calculus.id, "added to the remembered set Calculus (\(added?.set?.title ?? "none"))")
        d.check(added?.sortIndex == 1, "after the set's existing card: \(added?.sortIndex ?? -1)")
        d.check(sets.count == 1, "no new set made")
        // The remembered set was deleted: Add falls back to a new set.
        await d.press("Done")
        UserDefaults.standard.set(UUID().uuidString, forKey: "cards.lastSetID")
        await enterCardMode()
        await d.tapLine(1)
        await d.press("Add Card")
        let second = cards.first { $0.front.contains("3x^{2}") }
        d.check(second?.set?.title == "Derivatives", "a deleted remembered set falls back to a new set (\(second?.set?.title ?? "none"))")
    }

    private func cardNoHandwriting() async {
        await openNotes(lines: 2)
        await enterCardMode()
        await d.press("Keep Handwriting")
        await d.tapLine(0)
        await d.press("Back face")
        await d.tapLine(1)
        await d.snap("no handwriting")
        await d.press("Add Card")
        guard let card = cards.first else { return d.check(false, "a card was added") }
        d.check(card.frontInk == nil && card.backInk == nil, "Keep Handwriting off stores no ink")
        d.check(!card.front.isEmpty && !card.back.isEmpty, "text still stored")
    }

    private func cardAddDisabled() async {
        await openNotes(lines: 3)
        await enterCardMode()
        d.check(d.isEnabled("Add Card") == false, "Add disabled with nothing picked")
        await d.press("Back face")
        await d.tapLine(0)
        d.check(d.isEnabled("Add Card") == false, "Add disabled with only a back")
        await d.press("Front face")
        await d.tapLine(1)
        d.check(d.isEnabled("Add Card") == true, "Add enabled with a front")
        await d.tapLine(1)
        // A new line, picked before it's read.
        guard let canvas = d.canvas else { return d.check(false, "canvas") }
        var drawing = canvas.drawing
        drawing.append(TestInk.drawing(["2x=8"], top: 110 + 3 * 90))
        canvas.debugReplaceDrawing(drawing)
        await d.wait(3) { d.lines.count == 4 }
        canvas.debugTapLine(3)
        await d.pause(0.2)
        d.check(d.lines[safe: 3]?.isPending == true, "the new line is still being read")
        d.check(d.isEnabled("Add Card") == false, "Add waits while a picked line is being read")
        await d.snap("reading")
        let read = await d.waitForReadings()
        d.check(read, "the new line gets read")
        d.check(d.isEnabled("Add Card") == true, "Add enabled once it's read")
    }

    private func cardWriting() async {
        await openNotes(lines: 2)
        await enterCardMode()
        await d.tapLine(0)
        d.check(titles() == ["Front", "-"], "f(x) line picked: \(titles())")
        guard let canvas = d.canvas else { return d.check(false, "canvas") }
        // Write a new line above it: the picked line becomes line 2.
        let original = canvas.drawing
        var drawing = original
        drawing.append(TestInk.drawing(["2x=8"], top: 150))
        canvas.debugReplaceDrawing(drawing)
        await d.wait(5) { d.lines.count == 3 }
        await d.waitForReadings()
        d.check(d.lines.count == 3, "new line written in card mode (lines: \(d.lines.count))")
        let picked = d.lines.indices.filter { titles()[$0] == "Front" }
        d.check(picked.count == 1 && d.lines[picked[0]].readingText?.contains("x^{3}") == true,
                "the pick stays on the f(x) line after renumbering: \(titles()) \(d.lines.map { $0.readingText ?? "" })")
        await d.snap("renumbered")
        // Erase the picked line.
        let fLine = Set(d.lines[picked.first ?? 0].strokeIndices)
        let kept = canvas.drawing.strokes.enumerated().filter { !fLine.contains($0.offset) }.map(\.element)
        canvas.debugReplaceDrawing(PKDrawing(strokes: kept), actionName: "Erase")
        await d.wait(5) { d.lines.count == 2 }
        d.check(!titles().contains("Front"), "erasing the picked line drops it: \(titles())")
        d.check(d.isEnabled("Add Card") == false, "nothing left to add")
    }

    private func cardUndo() async {
        await openNotes(lines: 2)
        await enterCardMode()
        let kinds = d.kinds()
        await d.tapLine(1)
        d.check(d.isEnabled("Undo") == false, "picking a line isn't an undoable change")
        guard let canvas = d.canvas else { return d.check(false, "canvas") }
        var drawing = canvas.drawing
        drawing.append(TestInk.drawing(["2x=8"], top: 470))
        canvas.debugReplaceDrawing(drawing)
        await d.wait(5) { d.lines.count == 3 }
        d.check(d.isEnabled("Undo") == true, "writing is undoable")
        await d.press("Undo")
        let undone = await d.wait(5) { d.lines.count == 2 }
        d.check(undone, "Undo removes the new line")
        d.check(titles() == ["-", "Front"], "the pick survives undo: \(titles())")
        d.check(d.kinds() == kinds, "undo didn't change kinds: \(d.kinds())")
    }

    private func cardOpenNote(deleted: Bool) async {
        await openNotes(lines: 1)   // "Other" is newest, so it opens first
        await d.press("Sets")
        await d.press("Calculus", exact: false)
        let row = await d.wait(5) { d.exists("x^{3}", exact: false) }
        d.check(row, "card row shown")
        await d.press("x^{3}", exact: false)
        if deleted {
            let told = await d.wait(5) { d.exists("Source Note Deleted") }
            d.check(told, "the editor says the source note was deleted")
            d.check(!d.exists("Open Note"), "no Open Note button for a deleted note")
            await d.snap("card editor")
            return
        }
        let open = await d.wait(5) { d.exists("Open Note") }
        d.check(open, "Open Note offered for a card made from a note")
        await d.snap("card editor")
        await d.press("Open Note")
        await d.pause(2)
        do {
            let shown = await d.wait(10) { d.lines.count == 2 }
            d.check(shown, "Notes shows the card's note (lines: \(d.lines.count))")
            await d.waitForReadings()
            d.check(d.lines.first?.readingText?.contains("x^{3}") == true, "it's Derivatives: \(d.lines.first?.readingText ?? "")")
        }
        await d.snap("after open note")
    }

    private func cardStudy() async {
        await openNotes(lines: 2)
        await enterCardMode()
        await d.tapLine(0)
        await d.press("Back face")
        await d.tapLine(1)
        await d.press("Add Card")
        await d.press("Done")
        await d.press("Sets")
        await d.press("Derivatives", exact: false)
        await d.press("Study Now")
        let question = await d.wait(8) { d.exists("Show Answer") }
        d.check(question, "studying shows the card's front")
        await d.snap("front")
        await d.press("Show Answer")
        let rating = await d.wait(5) { d.exists("Rate Good") }
        d.check(rating, "the back and ratings are shown")
        await d.snap("back")
        await d.press("Rate Good")
        let movedOn = await d.wait(5) { !d.exists("Rate Good") }
        d.step("after rating: \(d.exists("Show Answer") ? "card again (learning step within learn-ahead)" : d.exists("Nothing Due Yet") ? "waiting" : d.exists("All Done for Now") ? "finished" : "unknown")")
        d.check(movedOn && (d.exists("Show Answer") || d.exists("Nothing Due Yet") || d.exists("All Done for Now")),
                "after rating, the session moves on")
        await d.snap("after rating")
        d.check(cards.first?.reviews.count == 1, "the rating was logged")
    }

    // MARK: Box tool

    private func enterBoxMode() async {
        await enterCardMode()
        await d.press("Box tool")
        d.check(d.canvas?.debugIsBoxMode == true, "Box tool puts the page in box mode (no ink)")
        d.check(d.exists("Hint: Drag a box over any handwriting. Tap a box to remove it."), "Box hint shown")
    }

    private func boxWholeLine() async {
        await openNotes(lines: 2)
        await enterCardMode()
        d.check(d.exists("Hint: Lines are found automatically. Leave space between lines, or use Box."),
                "Lines hint tells you to leave space or use Box")
        await d.press("Box tool")
        d.check(d.canvas?.debugIsBoxMode == true, "box mode on")
        await d.drawBox(d.box(aroundLine: 0))
        d.check(d.regionTitles() == ["Front"], "a Front box: \(d.regionTitles())")
        // The box is exactly line 1, so its reading is reused: Add is ready at once.
        d.check(d.isEnabled("Add Card") == true, "a box over a whole line reuses its reading (Add ready at once)")
        await d.press("Back face")
        await d.drawBox(d.box(aroundLine: 1))
        d.check(d.regionTitles() == ["Front", "Back"], "a Back box: \(d.regionTitles())")
        d.check(titles() == ["-", "-"], "boxes don't mark lines as picked: \(titles())")
        await d.snap("boxes")
        await d.press("Add Card")
        guard let card = cards.first else { return d.check(false, "a card was added") }
        d.check(card.front == "$$f(x)=x^{3}$$", "front from the box: \(card.front)")
        d.check(card.back == "$$f^{\\prime}(x)=3x^{2}$$", "back from the box: \(card.back)")
        d.check(card.frontInk != nil && card.backInk != nil, "handwriting kept")
        d.check(card.sourceLineKeys?.count == 2, "whole lines recorded for their marks")
        d.check(d.regionTitles().isEmpty, "boxes cleared after Add")
        d.check(titles() == ["▣ card", "▣ card"], "lines in the card are marked: \(titles())")
    }

    private func boxPartOfLine() async {
        await openNotes(lines: 1)
        d.check(d.lines.first?.composition == .mixed, "the line is text with math: \(d.lines.first?.readingText ?? "")")
        await enterBoxMode()
        // Box just the math after "Let".
        guard case .recognized(let runs)? = d.lines.first?.status,
              let math = runs.first(where: { $0.kind == .math }) else { return d.check(false, "line has a math run") }
        await d.drawBox(math.bounds.insetBy(dx: -8, dy: -12))
        d.check(d.regionTitles() == ["Front"], "box drawn")
        await d.snap("part box")
        let ready = await d.wait(30) { d.isEnabled("Add Card") == true }
        d.check(ready, "the boxed part gets read")
        await d.press("Add Card")
        guard let card = cards.first else { return d.check(false, "a card was added") }
        d.check(card.front == "$$x=4$$" || card.front == "$x=4$", "front is just the boxed math: \(card.front)")
        d.check(card.sourceLineKeys?.isEmpty == true, "a partly used line isn't marked as on a card")
        d.check(titles() == ["-"], "no mark on the partly used line: \(titles())")
    }

    private func boxTwoLines() async {
        await openNotes(lines: 2)
        await enterBoxMode()
        await d.drawBox(d.box(aroundLine: 0).union(d.box(aroundLine: 1)))
        d.check(d.regionTitles() == ["Front"], "one box over two lines")
        await d.wait(30) { d.isEnabled("Add Card") == true }
        await d.press("Add Card")
        guard let card = cards.first else { return d.check(false, "a card was added") }
        d.check(card.front == "$$f(x)=x^{3}$$\n$$f^{\\prime}(x)=3x^{2}$$", "both lines, in order: \(card.front)")
        d.check(card.back.isEmpty, "no back")
    }

    private func boxRemove() async {
        await openNotes(lines: 2)
        await enterBoxMode()
        // An empty box takes nothing.
        let below = d.box(aroundLine: 1).offsetBy(dx: 0, dy: 300)
        await d.drawBox(below)
        d.check(d.regionTitles().isEmpty, "an empty box isn't kept")
        d.check(d.exists("Status: That box has no handwriting in it."), "says the box has no handwriting")
        // A tiny drag isn't a box.
        await d.drawBox(CGRect(x: 100, y: 100, width: 4, height: 4))
        d.check(d.regionTitles().isEmpty, "a tiny drag draws nothing")
        // Tap a box to remove it.
        let rect = d.box(aroundLine: 0)
        await d.drawBox(rect)
        d.check(d.regionTitles() == ["Front"], "box drawn")
        await d.snap("before remove")
        d.canvas?.debugTap(at: CGPoint(x: rect.midX, y: rect.midY))
        await d.pause()
        d.check(d.regionTitles().isEmpty, "tapping a box removes it")
        d.check(d.isEnabled("Add Card") == false, "nothing left to add")
        // The half-area rule, on strokes made for it: a box takes a stroke when at least
        // half of the stroke's bounds are inside.
        func line(from x0: CGFloat, to x1: CGFloat, y: CGFloat) -> PKStroke {
            let points = stride(from: x0, through: x1, by: 5).map {
                PKStrokePoint(location: CGPoint(x: $0, y: y), timeOffset: 0, size: CGSize(width: 2, height: 2),
                              opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: points, creationDate: .now))
        }
        let stroke = line(from: 0, to: 100, y: 50)
        let drawing = PKDrawing(strokes: [stroke])
        let bounds = stroke.renderBounds
        let mostly = CGRect(x: bounds.minX - 5, y: 0, width: bounds.width * 0.6 + 5, height: 100)
        let little = CGRect(x: bounds.minX - 5, y: 0, width: bounds.width * 0.4 + 5, height: 100)
        d.check(NoteCardMaker.strokes(in: mostly, of: drawing).count == 1, "a stroke 60% inside is taken")
        d.check(NoteCardMaker.strokes(in: little, of: drawing).isEmpty, "a stroke 40% inside is left out")
    }

    private func boxMixTools() async {
        await openNotes(lines: 2)
        await enterCardMode()
        await d.tapLine(0)
        d.check(titles() == ["Front", "-"], "line 1 picked with Lines")
        await d.press("Box tool")
        await d.press("Back face")
        await d.drawBox(d.box(aroundLine: 1))
        d.check(d.regionTitles() == ["Back"], "line 2 boxed for the back")
        // In box mode a tap on a line (outside any box) does nothing to it.
        let kinds = d.kinds()
        await d.tapLine(0)
        d.check(titles() == ["Front", "-"] && d.kinds() == kinds, "taps in Box mode don't pick lines or switch kinds")
        await d.press("Lines tool")
        d.check(d.canvas?.debugIsBoxMode == false, "back to Lines: the Pencil writes again")
        d.check(titles() == ["Front", "-"] && d.regionTitles() == ["Back"], "switching tools keeps every pick")
        await d.snap("mixed")
        await d.press("Add Card")
        guard let card = cards.first else { return d.check(false, "a card was added") }
        d.check(card.front == "$$f(x)=x^{3}$$", "front from the line: \(card.front)")
        d.check(card.back == "$$f^{\\prime}(x)=3x^{2}$$", "back from the box: \(card.back)")
    }

    private func boxLeave() async {
        await openNotes(lines: 2)
        await enterBoxMode()
        await d.drawBox(d.box(aroundLine: 0))
        await d.press("Done")
        let closed = await d.wait(5) { !d.exists("Add Card") }
        d.check(closed, "Done leaves card mode from Box")
        d.check(d.canvas?.debugIsBoxMode == false, "the Pencil writes again after leaving")
        d.check(d.regionTitles().isEmpty, "boxes gone after leaving")
        // Writing works: new ink becomes a line.
        guard let canvas = d.canvas else { return d.check(false, "canvas") }
        var drawing = canvas.drawing
        drawing.append(TestInk.drawing(["x=4"], top: 110 + 2 * 90))
        canvas.debugReplaceDrawing(drawing)
        let wrote = await d.wait(5) { d.lines.count == 3 }
        d.check(wrote, "new ink becomes a line")
        await enterCardMode()
        d.check(d.canvas?.debugIsBoxMode == false, "card mode opens on the Lines tool again")
    }

    // MARK: Study page

    private func studyTapTogglesKind() async {
        let ready = await d.wait(10) { d.lines.count == 2 }
        d.check(ready, "study page shows 2 lines")
        await d.waitForReadings()
        let before = d.kinds()
        await d.tapLine(0)
        let switched = await d.wait(8) { d.kinds().first != before.first }
        d.check(switched, "on the study page a tap switches math/text: \(before) → \(d.kinds())")
    }

    private func studyMarkKeepsKind() async {
        let ready = await d.wait(10) { d.lines.count == 2 }
        d.check(ready, "study page shows 2 lines")
        await d.waitForReadings()
        let before = d.kinds()
        await d.press("Mark Answer Line")
        await d.tapLine(0)
        await d.pause(1.5)
        d.check(d.kinds() == before, "marking the answer keeps kinds: \(d.kinds())")
        d.check(titles().first == "Answer", "line 1 is the answer: \(titles())")
        await d.snap("marked")
        await d.press("Show Answer")
        let graded = await d.wait(30) { d.exists("Correct") }
        d.check(graded, "the marked line is graded correct")
    }
}

extension UIScripts {
    // MARK: Handwriting samples

    private var samples: [HandwritingSample] { HandwritingSamples.all() }

    /// Opens the fix sheet for line `index` (counting from 0), types `text`, and saves.
    private func fix(line index: Int, to text: String) async {
        if !d.exists("Fix Line \(index + 1)") {
            if d.isSelected("Lines List") != true { await d.press("Lines List") }
        }
        await d.press("Fix Line \(index + 1)")
        let open = await d.wait(5) { d.exists("Save Fix") || d.exists("Reading Is Right") }
        d.check(open, "the fix sheet opens for line \(index + 1)")
        await d.type(text, into: "Line Text")
        await d.press("Save Fix")
        let closed = await d.wait(5) { !d.exists("Save Fix") && !d.exists("Reading Is Right") }
        d.check(closed, "saving closes the fix sheet")
    }

    /// Back to the note from another tab. The editor is built again, so this also
    /// shows that a fix was saved, not just held in memory.
    private func backToNotes(expectingFirstLine fixed: String) async {
        await d.press("Notes")
        let read = await d.waitForReadings()
        d.check(read, "the note's lines are read again")
        let kept = await d.wait(5) { d.lines.first?.readingText == fixed }
        d.check(kept, "the fix is still there after the editor reopens: \(d.lines.first?.readingText ?? "-")")
    }

    private func turnOnSamplesInSettings() async {
        await d.press("Settings")
        await d.press("Save Handwriting Samples")
        let asked = await d.wait(5) { d.exists("Agree to Save Samples") }
        d.check(asked, "turning samples on asks first")
        await d.press("Agree to Save Samples")
        let on = await d.wait(5) { d.isSelected("Save Handwriting Samples") == true }
        d.check(on && HandwritingSamples.isEnabled, "agreeing turns samples on")
    }

    private func samplesOffSavesNothing() async {
        d.check(!HandwritingSamples.isEnabled, "samples are off by default")
        await openNotes(lines: 3)
        let before = d.lines.map { $0.readingText ?? "" }
        d.step("readings before: \(before)")
        await fix(line: 0, to: "g(x)=x^{3}")
        let fixed = await d.wait(5) { d.lines.first?.readingText == "g(x)=x^{3}" }
        d.check(fixed, "the page shows the fixed reading: \(d.lines.first?.readingText ?? "-")")
        d.check(d.kinds().first?.hasSuffix("math") == true, "a fixed math line stays math: \(d.kinds())")
        await fix(line: 2, to: "Let $x=5$")
        let mixed = await d.wait(5) { d.lines[safe: 2]?.readingText == "Let $x=5$" }
        d.check(mixed, "the mixed line reads as typed: \(d.lines[safe: 2]?.readingText ?? "-")")
        d.check(d.kinds()[safe: 2]?.hasSuffix("mixed") == true, "it is still mixed: \(d.kinds())")
        if case .recognized(let runs)? = d.lines[safe: 2]?.status {
            d.check(runs.map(\.kind) == [.text, .math], "text then math: \(runs.map(\.kind))")
            d.check(runs.allSatisfy { !$0.strokeIndices.isEmpty }, "each run keeps strokes")
        }
        d.check(d.lines[safe: 1]?.readingText == before[safe: 1], "the other line is untouched")
        await d.pause(2)
        d.check(d.lines.first?.readingText == "g(x)=x^{3}", "a late read doesn't undo the fix")
        await d.snap("fixed")
        d.check(HandwritingSamples.count == 0, "with samples off, fixes save nothing (\(HandwritingSamples.count))")
    }

    private func samplesConsentCancel() async {
        await d.press("Settings")
        d.check(d.isSelected("Save Handwriting Samples") == false, "samples start off")
        d.check(!d.exists("Export Samples"), "no sample tools while off with none saved")
        await d.press("Save Handwriting Samples")
        let asked = await d.wait(5) { d.exists("Agree to Save Samples") }
        d.check(asked, "turning samples on shows the consent screen")
        d.check(!HandwritingSamples.isEnabled, "nothing is on before agreeing")
        await d.snap("consent")
        await d.press("Not Now")
        let closed = await d.wait(5) { !d.exists("Agree to Save Samples") }
        d.check(closed, "Not Now closes it")
        d.check(d.isSelected("Save Handwriting Samples") == false && !HandwritingSamples.isEnabled,
                "Not Now leaves samples off")
        d.check(HandwritingSamples.defaults.object(forKey: HandwritingSamples.Key.consentedAt) == nil,
                "no consent is recorded")
        await d.press("Notes")
        await openNotes(lines: 2)
        await fix(line: 0, to: "g(x)=x^{3}")
        d.check(HandwritingSamples.count == 0, "a fix after Not Now saves nothing")
        await turnOnSamplesInSettings()
        d.check(HandwritingSamples.defaults.integer(forKey: HandwritingSamples.Key.consentVersion) == HandwritingSamples.consentVersion,
                "the consent version is recorded")
        d.check(HandwritingSamples.defaults.double(forKey: HandwritingSamples.Key.consentedAt) > 0,
                "the consent time is recorded")
        await d.snap("on")
    }

    private func samplesFix() async {
        await openNotes(lines: 2)
        let recognized = d.lines.first?.readingText
        let strokeCount = d.lines.first?.strokeIndices.count ?? 0
        await fix(line: 0, to: "g(x)=x^{3}")
        let saved = await d.wait(3) { HandwritingSamples.count == 1 }
        d.check(saved, "a fix saves one sample (\(HandwritingSamples.count))")
        if let sample = samples.first {
            d.check(sample.label == "g(x)=x^{3}", "label is the typed text: \(sample.label)")
            d.check(sample.source == .correction, "source is correction")
            d.check(sample.kind == .math, "kind is math: \(sample.kind)")
            d.check(sample.recognized == recognized, "keeps what was read: \(sample.recognized ?? "-")")
            d.check(sample.strokes.count == strokeCount, "keeps the line's \(strokeCount) strokes: \(sample.strokes.count)")
            let points = sample.strokes.flatMap { $0 }
            d.check(points.map(\.x).min() == 0 && points.map(\.y).min() == 0, "points start at the ink's corner")
            d.check(points.allSatisfy { $0.t >= 0 }, "times start at 0")
            d.check(!sample.recognizerVersion.isEmpty && sample.recognizerVersion != "unknown",
                    "records the reader version: \(sample.recognizerVersion)")
            let xml = sample.inkML
            d.check(xml.contains("<annotation type=\"normalizedLabel\">g(x)=x^{3}</annotation>"), "InkML has the label")
            d.check(xml.components(separatedBy: "<trace>").count - 1 == strokeCount, "InkML has one trace per stroke")
        }
        d.check(d.lines.first?.readingText == "g(x)=x^{3}", "the page shows the fix")
        // Typing the same reading again confirms rather than fixes.
        await d.press("Fix Line 1")
        let confirmable = await d.wait(5) { d.exists("Reading Is Right") }
        d.check(confirmable, "an unchanged reading offers Reading Is Right")
        await d.press("Cancel Fix")
        let cancelled = await d.wait(5) { !d.exists("Reading Is Right") }
        d.check(cancelled && HandwritingSamples.count == 1, "Cancel saves nothing")
    }

    private func samplesConfirm() async {
        await openNotes(lines: 2)
        let reading = d.lines[safe: 1]?.readingText
        await d.press("Lines List")
        await d.press("Fix Line 2")
        let offered = await d.wait(5) { d.exists("Reading Is Right") }
        d.check(offered, "the sheet offers Reading Is Right")
        await d.snap("sheet")
        await d.press("Reading Is Right")
        let saved = await d.wait(3) { HandwritingSamples.count == 1 }
        d.check(saved, "confirming saves one sample (\(HandwritingSamples.count))")
        if let sample = samples.first {
            d.check(sample.source == .confirmation, "source is confirmation")
            d.check(sample.label == reading && sample.recognized == reading, "label is the reading: \(sample.label)")
        }
        d.check(d.lines[safe: 1]?.readingText == reading, "the reading is unchanged")
    }

    private func samplesStudy(correct: Bool) async {
        let ready = await d.wait(10) { d.lines.count == 2 }
        d.check(ready, "study page shows 2 lines")
        await d.waitForReadings()
        await d.press("Show Answer")
        let graded = await d.wait(30) { d.exists(correct ? "Correct" : "Doesn't Match") }
        d.check(graded, "the answer is graded \(correct ? "correct" : "wrong")")
        d.check(HandwritingSamples.count == 0, "nothing is saved before rating")
        await d.press(correct ? "Rate Good" : "Rate Again")
        await d.pause(1)
        if correct {
            d.check(HandwritingSamples.count == 1, "rating a correct answer saves one sample (\(HandwritingSamples.count))")
            if let sample = samples.first {
                d.check(sample.source == .studyAnswer && sample.kind == .math, "a math study-answer sample")
                d.check(AnswerChecker.matches(sample.label, "3x^2", matching: .equivalent, tolerance: 0),
                        "label matches the answer: \(sample.label)")
                d.check(!sample.strokes.isEmpty, "has the answer's strokes (\(sample.strokes.count))")
            }
        } else {
            d.check(HandwritingSamples.count == 0, "a wrong answer saves nothing (\(HandwritingSamples.count))")
        }
    }

    private func samplesTurnOff() async {
        await openNotes(lines: 2)
        await fix(line: 0, to: "g(x)=x^{3}")
        d.check(HandwritingSamples.count == 1, "on: a fix saves a sample")
        await d.press("Settings")
        await d.press("Save Handwriting Samples")
        await d.pause(0.5)
        d.check(!d.exists("Agree to Save Samples"), "turning off doesn't ask")
        d.check(!HandwritingSamples.isEnabled && d.isSelected("Save Handwriting Samples") == false, "samples are off")
        d.check(d.exists("Saved Samples: 1"), "saved samples stay listed")
        await backToNotes(expectingFirstLine: "g(x)=x^{3}")
        await fix(line: 1, to: "h(x)=3x^{2}")
        d.check(d.lines[safe: 1]?.readingText == "h(x)=3x^{2}", "fixing still works when off")
        d.check(HandwritingSamples.count == 1, "off: no new sample (\(HandwritingSamples.count))")
    }

    private func samplesDelete() async {
        await openNotes(lines: 2)
        await fix(line: 0, to: "g(x)=x^{3}")
        await fix(line: 1, to: "h(x)=3x^{2}")
        d.check(HandwritingSamples.count == 2, "two fixes, two samples")
        await d.press("Settings")
        let listed = await d.wait(5) { d.exists("Saved Samples: 2") }
        d.check(listed, "Settings shows 2 saved samples")
        await d.snap("two samples")
        await d.press("Delete All Samples")
        let gone = await d.wait(5) { d.exists("Saved Samples: 0") }
        d.check(gone && HandwritingSamples.count == 0, "Delete All leaves none")
        d.check(d.isEnabled("Delete All Samples") == false && d.isEnabled("Export Samples") == false,
                "with none saved, Export and Delete are off")
        d.check(HandwritingSamples.isEnabled, "deleting doesn't turn saving off")
        await backToNotes(expectingFirstLine: "g(x)=x^{3}")
        await fix(line: 0, to: "k(x)=x")
        d.check(HandwritingSamples.count == 1, "saving goes on after deleting")
    }

    private func samplesExport() async {
        await openNotes(lines: 2)
        await fix(line: 0, to: "g(x)=x^{3}")
        await fix(line: 1, to: "h(x)=3x^{2}")
        await d.press("Settings")
        _ = await d.wait(5) { d.exists("Saved Samples: 2") }
        await d.press("Export Samples")
        let shared = await d.wait(8) { HandwritingSamples.lastExport != nil }
        d.check(shared, "Export makes a zip")
        await d.snap("share sheet")
        guard let zip = HandwritingSamples.lastExport else { return }
        let entries = ScenarioDriver.zipEntries(zip)
        d.step("zip entries: \(entries)")
        d.check(entries.filter { $0.hasSuffix(".inkml") }.count == 2, "the zip holds 2 InkML files")
        d.check(entries.contains { $0.hasSuffix("manifest.json") }, "the zip holds a manifest")
        let ids = Set(samples.map(\.inkMLFileName))
        d.check(Set(entries.compactMap { $0.split(separator: "/").last.map(String.init) }.filter { $0.hasSuffix(".inkml") }) == ids,
                "the files are the saved samples")
        // Kept in Documents so the Mac can pull it and check it with ml/.
        let copy = URL.documentsDirectory.appending(path: "scenario-samples-export.zip")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: zip, to: copy)
    }
}

extension UIScripts {
    // MARK: PDFs

    private var pdfItems: [PDFItem] { (try? context.fetch(FetchDescriptor<PDFItem>())) ?? [] }
    private var pdfNotes: [PDFNote] { (try? context.fetch(FetchDescriptor<PDFNote>(sortBy: [SortDescriptor(\.createdAt)]))) ?? [] }

    /// Opens the PDF titled `title` from the Notes list and waits for its reader.
    @discardableResult
    private func openPDF(_ title: String = "Calculus") async -> PDFReaderController? {
        if d.exists("Notes") { await d.press("Notes") }
        if d.pdfReader?.item.title != title { await d.press("PDF: \(title)") }
        let open = await d.wait(10) { d.pdfReader?.item.title == title && d.exists("Page", exact: false) }
        d.check(open, "the \(title) PDF opens in the reader")
        await d.pause(1)
        return d.pdfReader
    }

    private func pdfImport() async {
        d.check(pdfItems.isEmpty, "no PDFs at first")
        do {
            let item = try PDFStore.importFile(at: TestPDF.file(title: "Calculus Notes"), into: context)
            d.check(item.pageCount == TestPDF.pageCount, "imported with \(TestPDF.pageCount) pages: \(item.pageCount)")
            d.check(FileManager.default.fileExists(atPath: item.fileURL.path(percentEncoded: false)), "the file is copied into the app")
            d.check(item.fileURL.deletingLastPathComponent().standardizedFileURL == PDFStore.directory.standardizedFileURL,
                    "the copy lives in the PDFs folder")
        } catch {
            d.check(false, "import failed: \(error)")
        }
        let listed = await d.wait(5) { d.exists("PDF: Calculus Notes") }
        d.check(listed, "the PDF is in the Notes list")
        do {
            try PDFStore.importFile(at: TestPDF.brokenFile(), into: context)
            d.check(false, "a broken file is refused")
        } catch PDFStore.ImportError.unreadable {
            d.check(true, "a broken file is refused as unreadable")
        } catch {
            d.check(false, "a broken file gives the wrong error: \(error)")
        }
        d.check(pdfItems.count == 1, "the broken file adds nothing (\(pdfItems.count))")
        await openPDF("Calculus Notes")
        d.check(d.exists("Page 1 of 5"), "the reader starts on page 1 of 5")
        d.check(d.pdfReader?.document?.pageCount == 5, "the reader has 5 pages")
        await d.snap("reader")
    }

    private func pdfPages() async {
        guard let reader = await openPDF() else { return }
        d.check(d.exists("Page 1 of 5"), "starts on page 1")
        reader.go(toPage: 3)
        let moved = await d.wait(5) { d.exists("Page 4 of 5") }
        d.check(moved, "going to page 4 shows Page 4 of 5")
        await d.pause(1.5)
        d.check(pdfItems.first?.lastPageIndex == 3, "the page is remembered: \(pdfItems.first?.lastPageIndex ?? -1)")
        await d.snap("page 4")
        await d.press("Sets")
        await d.press("Notes")
        let reopened = await d.wait(10) { d.pdfReader != nil && d.exists("Page 4 of 5") }
        d.check(reopened, "coming back reopens on page 4")
        d.check(d.pdfReader !== reader || reader.currentPage == 3, "the reader shows page 4 after reopening")
    }

    private func pdfSearch() async {
        guard let reader = await openPDF() else { return }
        await d.type(TestPDF.searchWord.lowercased(), into: "Search PDF")
        await d.press("Run Search")
        let found = await d.wait(5) { d.exists("Result 1 of 1") }
        d.check(found, "search finds the word once (case ignored)")
        d.check(reader.searchResultPage == 2, "the match is on page 3: \((reader.searchResultPage ?? -1) + 1)")
        let shown = await d.wait(5) { d.exists("Page 3 of 5") }
        d.check(shown, "the reader moves to page 3")
        await d.snap("found")
        await d.type("zebra", into: "Search PDF")
        await d.press("Run Search")
        await d.pause(0.5)
        d.check(reader.searchResults.isEmpty && !d.exists("Result", exact: false), "a missing word finds nothing")
    }

    private func pdfRenameDelete() async {
        guard await openPDF() != nil, let item = pdfItems.first else { return }
        let set = ProblemSet(title: "Kept")
        context.insert(set)
        if let note = pdfNotes.first { try? PDFStore.makeCards(from: [note], in: set, swapped: false, context: context) }
        item.title = "Limits"
        try? context.save()
        let renamed = await d.wait(5) { d.pdfReader?.item.displayTitle == "Limits" }
        d.check(renamed, "the new title is used")
        let file = item.fileURL
        await d.press("Delete This PDF")
        let asked = await d.wait(5) { d.exists("Delete PDF") }
        d.check(asked, "deleting asks first")
        await d.snap("confirm delete")
        await d.press("Confirm Delete PDF")
        let gone = await d.wait(5) { pdfItems.isEmpty }
        d.check(gone, "the PDF is deleted")
        d.check(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)), "its file is removed")
        d.check(pdfNotes.isEmpty, "its notes are deleted")
        d.check(cards.count == 1 && cards.first?.frontImage != nil, "cards made from its notes stay")
        d.check(!d.exists("PDF: Limits") && d.pdfReader == nil, "it's gone, and the reader closes")
    }

    private func pdfInk() async {
        guard let reader = await openPDF() else { return }
        await d.press("Pen Tool")
        d.check(reader.tool == .pen && reader.pdfView.isInMarkupMode, "Pen turns on writing")
        let shown = await d.wait(5) { reader.debugVisibleCanvasPages.contains(0) }
        d.check(shown, "page 1 has a canvas: \(reader.debugVisibleCanvasPages)")
        var stroke = TestInk.drawing(["x=4"])
        stroke.transform(using: CGAffineTransform(translationX: 0, y: 300))
        let drew = reader.debugDraw(stroke, onPage: 0)
        d.check(drew, "ink is drawn on page 1")
        let saved = await d.wait(5) { !(pdfItems.first?.pageInk[0]?.strokes.isEmpty ?? true) }
        d.check(saved, "the ink is saved with the PDF")
        let count = reader.ink(onPage: 0).strokes.count
        d.check(count == stroke.strokes.count, "all \(stroke.strokes.count) strokes kept: \(count)")
        d.check(reader.ink(onPage: 1).strokes.isEmpty, "page 2 has no ink")
        let bounds = reader.ink(onPage: 0).bounds
        d.check(abs(bounds.minY - stroke.bounds.minY) < 2, "ink is kept in page points (\(Int(bounds.minY)) vs \(Int(stroke.bounds.minY)))")
        await d.snap("ink")
        d.check(d.isEnabled("PDF Undo") == true, "Undo is on after writing")
        await d.press("PDF Undo")
        let undone = await d.wait(5) { reader.ink(onPage: 0).strokes.isEmpty }
        d.check(undone, "Undo removes the ink")
        reader.redo()
        let redone = await d.wait(5) { reader.ink(onPage: 0).strokes.count == count }
        d.check(redone, "Redo brings it back")
        await d.pause(1.5)
        await d.press("Sets")
        await d.press("Notes")
        let reopened = await d.wait(10) { d.pdfReader != nil && d.pdfReader !== reader }
        d.check(reopened, "a new reader shows after coming back")
        let kept = await d.wait(5) { d.pdfReader?.ink(onPage: 0).strokes.count == count }
        d.check(kept, "the ink is still on page 1 after reopening")
        if let item = pdfItems.first {
            let fresh = PDFReaderController(item: item, context: context)
            d.check(fresh.ink(onPage: 0).strokes.count == count, "a fresh reader loads the saved ink")
            fresh.close()
        }
        await d.press("Select Tool")
        d.check(d.pdfReader?.pdfView.isInMarkupMode == false, "Select turns writing off")
    }

    private func pdfNoteBox() async {
        guard let reader = await openPDF() else { return }
        await d.press("Note Box Tool")
        d.check(reader.tool == .box, "Note Box is on")
        reader.debugBox(CGRect(x: 100, y: 100, width: 6, height: 6), onPage: 0)
        await d.pause(0.8)
        d.check(!d.exists("Save PDF Note"), "a tiny box does nothing")
        reader.debugBox(TestPDF.definitionRect.insetBy(dx: -6, dy: -6), onPage: 0)
        let opened = await d.wait(5) { d.exists("Save PDF Note") }
        d.check(opened, "a box opens the note editor")
        await d.snap("editor")
        await d.press("Cancel PDF Note")
        await d.pause(0.8)
        d.check(pdfNotes.isEmpty, "Cancel makes no note")
        reader.debugBox(TestPDF.definitionRect.insetBy(dx: -6, dy: -6), onPage: 0)
        _ = await d.wait(5) { d.exists("Save PDF Note") }
        await d.type("limits intro", into: "PDF Note Text")
        await d.press("Save PDF Note")
        let saved = await d.wait(5) { pdfNotes.count == 1 }
        d.check(saved, "Save makes one note")
        guard let note = pdfNotes.first else { return }
        d.check(note.pageIndex == 0, "on page 1")
        d.check(note.quotedText.contains("limit describes"), "captures the printed text: \(note.quotedText)")
        d.check(!note.isTextSelection, "marked as a box")
        d.check(note.snapshot.flatMap(UIImage.init(data:)) != nil, "keeps a picture of the portion")
        d.check(note.text == "limits intro", "keeps what was typed")
        d.check(abs(note.rect.minY - (TestPDF.definitionRect.minY - 6)) < 2 && abs(note.rect.minX - (TestPDF.definitionRect.minX - 6)) < 2,
                "the portion is where the box was: \(note.rect)")
        let marked = await d.wait(3) { reader.markedNoteIDs.contains(note.id) }
        d.check(marked, "the portion is marked on the page")
        await d.snap("marked")
    }

    private func pdfNoteSelection() async {
        guard let reader = await openPDF() else { return }
        d.check(!d.exists("Add Note"), "no Add Note without a selection")
        let selected = reader.debugSelect(TestPDF.searchWord)
        d.check(selected, "text is selected")
        let offered = await d.wait(3) { d.exists("Add Note") }
        d.check(offered, "a selection offers Add Note")
        await d.press("Add Note")
        let opened = await d.wait(5) { d.exists("Save PDF Note") }
        d.check(opened, "Add Note opens the editor")
        await d.press("Save PDF Note")
        let saved = await d.wait(5) { pdfNotes.count == 1 }
        d.check(saved, "saving with nothing written still makes a note")
        guard let note = pdfNotes.first else { return }
        d.check(note.isTextSelection, "marked as a selection")
        d.check(note.quotedText == TestPDF.searchWord, "keeps the selected text: \(note.quotedText)")
        d.check(note.pageIndex == 2, "on page 3: \(note.pageIndex + 1)")
        d.check(!note.hasWriting, "nothing written")
    }

    private func pdfNoteTap() async {
        guard let reader = await openPDF(), let note = pdfNotes.first else { return }
        let marked = await d.wait(3) { reader.markedNoteIDs == [note.id] }
        d.check(marked, "the note is marked on the page")
        reader.debugTapNote(note)
        let opened = await d.wait(5) { d.exists("Delete PDF Note") }
        d.check(opened, "tapping the mark opens the note")
        await d.type("limits, intro", into: "PDF Note Text")
        await d.press("Save PDF Note")
        await d.pause(0.8)
        d.check(note.text == "limits, intro", "editing saves: \(note.text)")
        d.check(pdfNotes.count == 1, "editing makes no new note")
        await d.press("Pen Tool")
        reader.debugTapNote(note)
        await d.pause(0.8)
        d.check(!d.exists("Delete PDF Note"), "with Pen on, a tap doesn't open notes")
        await d.press("Select Tool")
        reader.debugTapNote(note)
        _ = await d.wait(5) { d.exists("Delete PDF Note") }
        await d.press("Delete PDF Note")
        let gone = await d.wait(5) { pdfNotes.isEmpty }
        d.check(gone, "Delete removes the note")
        let unmarked = await d.wait(3) { reader.markedNoteIDs.isEmpty }
        d.check(unmarked, "and its mark")
    }

    private func pdfNotesView() async {
        guard await openPDF("Calculus") != nil else { return }
        await d.press("All PDF Notes")
        let shown = await d.wait(5) { d.exists("Shown: 4") }
        d.check(shown, "all 4 notes from both PDFs are listed")
        await d.snap("all notes")
        await d.press("Filter: Calculus")
        let filtered = await d.wait(3) { d.exists("Shown: 3") }
        d.check(filtered, "filtering by PDF shows its 3 notes")
        await d.press("Select Notes")
        d.check(d.isEnabled("Make Cards from Notes") == false, "Make Cards needs a selection")
        await d.press("PDF Note: def of limit")
        if let portionOnly = pdfNotes.first(where: { $0.text.isEmpty && $0.pdf?.title == "Calculus" }) {
            await d.press("PDF Note: \(portionOnly.quotedText.prefix(20))")
        }
        let picked = ScenarioControls.entries.filter { $0.key.hasPrefix("PDF Note:") && $0.value.selected }.count
        d.check(picked == 2, "two notes selected (\(picked))")
        await d.press("Make Cards from Notes")
        let sheet = await d.wait(5) { d.exists("Confirm Make Cards") }
        d.check(sheet, "the make cards sheet opens")
        await d.snap("make cards")
        await d.press("Confirm Make Cards")
        let made = await d.wait(5) { cards.count == 2 }
        d.check(made, "two cards are made (\(cards.count))")
        d.check(sets.first?.title == "Calculus", "in a new set named after the PDF: \(sets.first?.title ?? "-")")
        if let fromSelection = cards.first(where: { $0.back == "def of limit" }) {
            d.check(fromSelection.front.contains("limit describes") && fromSelection.frontImage == nil,
                    "a selection's card has its text on the front: \(fromSelection.front)")
        } else {
            d.check(false, "a card with the note on the back")
        }
        if let fromBox = cards.first(where: { $0.frontImage != nil }) {
            d.check(fromBox.front.isEmpty && fromBox.back.isEmpty, "a box's card has the picture on the front and nothing written on the back")
        } else {
            d.check(false, "a card with a picture on the front")
        }
        d.check(pdfNotes.filter { $0.cardID != nil }.count == 2, "both notes know their card")
        d.check(cards.allSatisfy { $0.sourcePDFNoteID != nil }, "cards know their note")
        await d.press("Without Cards Only")
        let remaining = await d.wait(3) { d.exists("Shown: 1") }
        d.check(remaining, "without cards, 1 Calculus note is left")
        await d.press("Without Cards Only")
        await d.press("Filter: All PDFs")
        await d.press("Select Notes")
        await d.press("PDF Note: physics note")
        await d.press("Make Cards from Notes")
        _ = await d.wait(5) { d.exists("Confirm Make Cards") }
        await d.press("Note on Front")
        await d.press("Confirm Make Cards")
        let swapped = await d.wait(5) { cards.count == 3 }
        d.check(swapped, "a third card is made")
        if let card = cards.first(where: { $0.front == "physics note" }) {
            d.check(card.back.contains("limit describes"), "swapped: the note on the front, the portion on the back")
            d.check(card.set?.title == "Calculus", "into the last set used: \(card.set?.title ?? "-")")
        } else {
            d.check(false, "a card with the note on the front")
        }
        // Opening a note jumps to its page.
        d.check(d.isSelected("Select Notes") == false, "making cards leaves selection")
        await d.press("PDF Note: sum rule")
        let jumped = await d.wait(8) { d.exists("Page 3 of 5") }
        d.check(jumped, "opening a note shows its page in the PDF (reader page \((d.pdfReader?.currentPage ?? -1) + 1), last page \((pdfItems.first { $0.title == "Calculus" }?.lastPageIndex ?? -1) + 1), list open: \(d.exists("Shown:", exact: false)))")
        await d.snap("jumped")
    }

    private func pdfCardStudy() async {
        let shown = await d.wait(8) { d.exists("Show Answer") }
        d.check(shown, "studying shows the card")
        d.check(d.exists("Card picture"), "the front shows the PDF portion")
        await d.snap("front")
        await d.press("Show Answer")
        let back = await d.wait(5) { d.exists("Rate Good") }
        d.check(back, "the back is shown")
        await d.snap("back")
    }
}

extension UIScripts {
    /// A picture of the page on the front, handwritten math on the back: Write Math reads
    /// the handwriting into LaTeX, the card checks written answers against it, and study
    /// marks a matching answer correct.
    func pdfWriteMath() async {
        guard let reader = await openPDFForMath() else { return }
        reader.go(toPage: 1)
        await d.pause(1)
        await d.press("Note Box Tool")
        reader.debugBox(TestPDF.typesetRect.insetBy(dx: -10, dy: -10), onPage: 1)
        let opened = await d.wait(5) { d.exists("Save PDF Note") }
        d.check(opened, "a box opens the note editor")
        await d.press("Write PDF Note Math")
        let sheet = await d.wait(5) { d.textField("Write Math Ink") != nil }
        d.check(sheet, "Write Math opens the handwriting sheet")
        d.check(d.isEnabled("Use Written Math") == false, "nothing to use before writing")
        await d.type("3x^2", into: "Write Math Ink")
        let recognized = await d.wait(30) { d.isEnabled("Use Written Math") == true }
        d.check(recognized, "the handwriting is read")
        await d.snap("sheet")
        await d.press("Use Written Math")
        let back = await d.wait(5) { d.textField("Write Math Ink") == nil }
        d.check(back, "Use closes the sheet")
        let text = d.textField("PDF Note Text") ?? ""
        d.step("note text: \(text)")
        d.check(text.hasPrefix("$$") && text.hasSuffix("$$") && text.contains("3x"), "the math goes in as $$…$$: \(text)")
        d.check(d.exists("Note preview"), "and shows a preview")
        await d.snap("note")
        await d.press("Save PDF Note")
        let saved = await d.wait(5) { pdfNotes.count == 1 }
        d.check(saved, "the note saves")
        guard let note = pdfNotes.first else { return }

        let set = ProblemSet(title: "PDF math")
        context.insert(set)
        guard let card = try? PDFStore.makeCards(from: [note], in: set, swapped: false, context: context).first else {
            d.check(false, "making a card failed")
            return
        }
        d.check(card.frontImage != nil && card.front.isEmpty, "the front is the picture of the page")
        d.check(card.back == note.text, "the back is the written math")
        let answer = card.answers.first?.latex ?? ""
        d.check(card.answers.count == 1 && answer.contains("3x"), "the written math is the answer to check: \(answer)")
        d.check(PDFStore.answer(in: "a quadratic $x^2$") == nil && PDFStore.answer(in: "$a$ and $b$") == nil
                && PDFStore.answer(in: "$x$") == "x", "only a note that is just math becomes an answer")
        if let swappedCard = try? PDFStore.makeCards(from: [note], in: set, swapped: true, context: context).first {
            d.check(swappedCard.answers.isEmpty && swappedCard.backImage != nil, "with the picture on the back, nothing is checked")
            context.delete(swappedCard)
        }

        let session = StudySession(set: set, context: context, answerSource: .lastLine)
        session.page.drawing = TestInk.drawing(["3x^2"])
        _ = await d.wait(10) { !session.page.lines.isEmpty }
        session.reveal()
        let checked = await d.wait(30) {
            if case .correct = session.check { true } else if case .incorrect = session.check { true } else { false }
        }
        if case .correct(let latex) = session.check {
            d.check(true, "study marks a matching written answer correct (\(latex))")
        } else {
            d.check(false, "study check: \(String(describing: session.check)) (finished: \(checked))")
        }
    }

    private func openPDFForMath() async -> PDFReaderController? {
        if d.exists("Notes") { await d.press("Notes") }
        await d.press("PDF: Calculus")
        let open = await d.wait(10) { d.pdfReader?.item.title == "Calculus" && d.exists("Page", exact: false) }
        d.check(open, "the PDF opens")
        await d.pause(1)
        return d.pdfReader
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
