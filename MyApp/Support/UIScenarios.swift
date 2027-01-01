#if DEBUG
import Foundation
import MathDBCore
import PDFKit
import PencilKit
import SwiftData
import SwiftUI
import UIKit
import WebKit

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
    case pdfErase = "pdf-erase"
    case pdfHighlight = "pdf-highlight"
    case pdfPostil = "pdf-postil"
    case pdfTools = "pdf-tools"
    case pdfWorkspace = "pdf-workspace"
    /// For tools/touch: waits while real touches make and open postils.
    case pdfPostilTouch = "pdf-postil-touch"
    case pdfAsk = "pdf-ask"
    case pdfBook = "pdf-book"
    case pdfChat = "pdf-chat"
    /// Not in the suite: the Linear Algebra PDF open with Claude connected, for tools/touch.
    case pdfChatTouch = "pdf-chat-touch"
    /// Not in the suite: the small book left open for tools/touch to look things up in.
    case pdfBookTouch = "pdf-book-touch"
    /// Not in the suite: the Calculus PDF left open for tools/touch to write on, erase, and ask about.
    case pdfEraseTouch = "pdf-erase-touch"
    case pdfCardCircle = "pdf-card-circle"
    /// Not in the suite: opens the Calculus PDF making a card, then only reports what the
    /// card holds, so a UI test outside the app can drive it with real touches.
    case pdfTouch = "pdf-touch"
    case foldersCreateMove = "folders-create-move"
    case foldersManage = "folders-manage"
    /// Cards from a PDF in a folder go to the folder's set; a PDF not in one gets a set
    /// with its title shortened; renaming the folder renames its set.
    case cardsFolderSet = "cards-folder-set"
    /// Study All Due mixes the sets' cards, each set keeping its own limits.
    case studyAllDue = "study-all-due"
    /// A set's cards beside the selected one; the editor's answer switch.
    case setDetailPane = "set-detail-pane"
    /// Not in the suite: the Notes list with two notes and a PDF, left open for
    /// tools/touch to drive with real touches.
    case foldersTouch = "folders-touch"
    case pdfCardWriteMath = "pdf-card-write-math"
    case pdfCardClear = "pdf-card-clear"
    case pdfCardSelection = "pdf-card-selection"
    case pdfCardShowInPDF = "pdf-card-show-in-pdf"
    case pdfCardReadMath = "pdf-card-read-math"
    /// The real math server (network; not in the default run).
    case pdfCardReadMathLive = "pdf-card-read-math-live"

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
        // Never the user's Claude key, or Anthropic.
        ClaudeAccount.shared.service = "com.ravonhenson.mathdb.claude.scenario"
        ClaudeAccount.shared.disconnect()
        StandInClaude.install()
        PDFStore.directory = FileManager.default.temporaryDirectory
            .appending(path: "scenario-pdfs-\(UUID().uuidString)", directoryHint: .isDirectory)

        switch scenario {
        case .pdfCardShowInPDF:
            let pdf = try TestPDF.importPDF(title: "Calculus", into: context)
            let set = ProblemSet(title: "PDF cards")
            context.insert(set)
            let card = Problem(front: "What is the derivative of a sum?", back: "The sum of the derivatives.", sortIndex: 0)
            card.pdfSource = PDFSource(pdfID: pdf.id, pageIndex: 2, rect: TestPDF.searchRect)
            card.set = set
            context.insert(card)
            try context.save()
            let session = StudySession(set: set, context: context)
            root = AnyView(StudyView(session: session, context: context).modelContainer(container))
        case .samplesStudyCorrect, .samplesStudyWrong:
            let set = ProblemSet(title: "Study samples")
            context.insert(set)
            let card = Problem(front: "Differentiate $f(x) = x^3$.", answers: [AcceptedAnswer(latex: "3x^2")], sortIndex: 0)
            card.set = set
            context.insert(card)
            try context.save()
            let session = StudySession(set: set, context: context)
            session.page.drawing = TestInk.drawing(["f(x)=x^3", scenario == .samplesStudyCorrect ? "3x^2" : "x=4"])
            root = AnyView(StudyView(session: session, context: context).modelContainer(container))
        case .studyTapTogglesKind:
            let set = ProblemSet(title: "Study taps")
            context.insert(set)
            let card = Problem(front: "Differentiate $f(x) = x^3$.", answers: [AcceptedAnswer(latex: "3x^2")], sortIndex: 0)
            card.set = set
            context.insert(card)
            try context.save()
            let session = StudySession(set: set, context: context)
            session.page.drawing = TestInk.drawing(["f(x)=x^3", "x=4"])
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
        case .studyTapTogglesKind, .samplesStudyCorrect, .samplesStudyWrong:
            break
        case .samplesOffSavesNothing:
            _ = Seed.note("Fixes", Seed.derivatives + [SeedLine(ink: "Let", mode: .text, then: (ink: "x=4", mode: .math))],
                          into: context)
        case .samplesConsentCancel, .samplesFix, .samplesConfirm, .samplesTurnOff, .samplesDelete, .samplesExport:
            _ = Seed.note("Derivatives", Seed.derivatives, into: context)
        case .pdfImport, .pdfCardShowInPDF:
            break
        case .foldersCreateMove, .foldersManage, .foldersTouch:
            let vectors = Seed.note("Vectors", Seed.derivatives, into: context, updated: .now.addingTimeInterval(-60))
            let limits = Seed.note("Limits", [SeedLine(ink: "x=4")], into: context, updated: .now.addingTimeInterval(-120))
            let pdf = try? TestPDF.importPDF(title: "Calculus", into: context)
            if scenario == .foldersManage {
                let algebra = Folder(name: "Algebra", sortIndex: 0), calculus = Folder(name: "Calculus", sortIndex: 1)
                context.insert(algebra); context.insert(calculus)
                vectors.folder = algebra
                limits.folder = calculus
                pdf?.folder = calculus
            }
        case .setDetailPane:
            let set = ProblemSet(title: "Calc 1")
            context.insert(set)
            let theorem = Problem(front: "Theorem: for vectors $\\mathbf{P}$ and $\\mathbf{Q}$,",
                                  back: "$$\\mathbf{P}\\cdot\\mathbf{Q}=\\mathbf{Q}\\cdot\\mathbf{P}$$", sortIndex: 0)
            let derivative = Problem(front: "Differentiate $x^3$.", back: "$$3x^2$$", sortIndex: 1)
            for card in [theorem, derivative] { card.set = set; context.insert(card) }
        case .studyAllDue:
            for (title, count, limit) in [("Calc 1", 3, 20), ("Real Analysis", 3, 2)] {
                let set = ProblemSet(title: title)
                var study = StudySettings.default
                study.newCardsPerDay = limit
                set.study = study
                context.insert(set)
                for n in 0..<count {
                    let card = Problem(front: "\(title) card \(n + 1): what is $\\frac{d}{dx} x^{\(n + 2)}$?",
                                       back: "$$\(n + 2)x^{\(n + 1)}$$", sortIndex: n)
                    card.set = set
                    context.insert(card)
                }
            }
        case .cardsFolderSet:
            let folder = Folder(name: "Calc 1", sortIndex: 0)
            context.insert(folder)
            let pdf = try? TestPDF.importPDF(title: "Calculus", into: context)
            pdf?.folder = folder
            _ = try? TestPDF.importPDF(title: "Jane Doe - Real Analysis, 2nd Edition (2020)", into: context)
        case .pdfBook, .pdfBookTouch, .pdfAsk, .pdfChat, .pdfChatTouch, .pdfPostil, .pdfPostilTouch, .pdfTools, .pdfWorkspace:
            _ = try? TestPDF.importBook(title: "Linear Algebra", into: context)
            _ = try? TestPDF.importPDF(title: "Calculus", into: context)
        case .pdfPages, .pdfSearch, .pdfInk, .pdfErase, .pdfHighlight, .pdfEraseTouch, .pdfRenameDelete, .pdfCardCircle, .pdfTouch, .pdfCardWriteMath, .pdfCardClear, .pdfCardSelection,
             .pdfCardReadMath, .pdfCardReadMathLive:
            _ = try? TestPDF.importPDF(title: "Calculus", into: context)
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
        case .pdfErase: await pdfErase()
        case .pdfHighlight: await pdfHighlight()
        case .pdfPostil: await pdfPostil()
        case .pdfTools: await pdfTools()
        case .pdfWorkspace: await pdfWorkspace()
        case .pdfAsk: await pdfAsk()
        case .pdfBook: await pdfBook()
        case .pdfChat: await pdfChat()
        case .pdfChatTouch:
            await openPDF("Linear Algebra")
            StandInClaude.answer = TestPDF.longAnswer
            try? await ClaudeAccount.shared.connect(StandInClaude.goodKey)
            await d.pause(600)
            d.check(true, "touch session over")
        case .pdfBookTouch, .pdfPostilTouch:
            await openPDF("Linear Algebra")
            await d.pause(600)
            d.check(true, "touch session over")
        case .pdfEraseTouch:
            await openPDF()
            await d.pause(600)
            d.check(true, "touch session over")
        case .pdfCardCircle: await pdfCardCircle()
        case .pdfTouch: await pdfTouch()
        case .foldersCreateMove: await foldersCreateMove()
        case .foldersManage: await foldersManage()
        case .cardsFolderSet: await cardsFolderSet()
        case .studyAllDue: await studyAllDue()
        case .setDetailPane: await setDetailPane()
        case .foldersTouch:
            await showLibrary()
            await d.pause(600)
            d.check(true, "touch session over")
        case .pdfCardWriteMath: await pdfCardWriteMath()
        case .pdfCardClear: await pdfCardClear()
        case .pdfCardSelection: await pdfCardSelection()
        case .pdfCardShowInPDF: await pdfCardShowInPDF()
        case .pdfCardReadMath: await pdfCardReadMath()
        case .pdfCardReadMathLive: await pdfCardReadMathLive()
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
        await d.press("Study")
        await d.press("Calculus", exact: false)
        let row = await d.wait(5) { d.exists("x^{3}", exact: false) }
        d.check(row, "card row shown")
        await d.press("x^{3}", exact: false)
        // A wide window selects the card beside the list; Edit opens it.
        if d.exists("Edit Card") { await d.press("Edit Card") }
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
        await d.press("Study")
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

    /// Opens the PDF titled `title` from the Notes list and waits for its reader.
    @discardableResult
    private func openPDF(_ title: String = "Calculus") async -> PDFReaderController? {
        if d.exists("Notes") { await d.press("Notes") }
        if d.pdfReader?.item.title != title { await d.press("PDF: \(title)") }
        let open = await d.wait(10) { d.pdfReader?.item.title == title && d.exists("Page", exact: false) }
        d.check(open, "the \(title) PDF opens in the reader")
        await d.pause(1)
        // Never the real math server: scenarios that read math put in a stand-in.
        d.pdfReader?.mathReader = nil
        UserDefaults.standard.removeObject(forKey: AppSettings.Key.cardsCircleMode)
        return d.pdfReader
    }

    /// Circling printed math sends a picture of it to the math server, and the LaTeX that
    /// comes back goes on the card; prose stays text; when the server fails, the printed
    /// text goes on instead and the message says why.
    private func pdfCardReadMath() async {
        guard let reader = await openPDF() else { return }
        let server = StandInMathServer(latex: TestPDF.typesetLaTeX)
        reader.mathReader = server
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { reader.composer != nil }
        guard let composer = reader.composer else { return d.check(false, "the composer opens") }
        d.check(composer.circleMode == .auto, "circles read Auto at first")

        // Prose: text, no server.
        reader.debugCircle(TestPDF.definitionRect.insetBy(dx: -8, dy: -8), onPage: 0)
        _ = await d.wait(3) { composer.front == TestPDF.definition }
        d.check(composer.front == TestPDF.definition && server.pictures.isEmpty,
                "prose is taken as text, without the server: \(composer.front)")
        await d.press("Composer Back")

        // Printed math: the picture goes to the server; the card gets its LaTeX.
        server.delay = 1.5
        reader.debugCircle(TestPDF.typesetRect.insetBy(dx: -8, dy: -8), onPage: 1)
        let sent = await d.wait(3) { server.pictures.count == 1 }
        d.check(sent, "printed math is sent as a picture")
        d.check(composer.isReading && d.isEnabled("PDF Add Card") == false, "Add Card waits while the math is read")
        await d.snap("reading")
        if let picture = server.pictures.first, let image = UIImage(data: picture) {
            let size = image.size.applying(.init(scaleX: image.scale, y: image.scale))
            d.check(abs(size.width - (TestPDF.typesetRect.width + 16) * 3) <= 6
                    && abs(size.height - (TestPDF.typesetRect.height + 16) * 3) <= 6,
                    "the picture is the circled part at 3x: \(size)")
            d.check(Self.inkFraction(image) > 0.01, "and has the math in it (not blank): \(Self.inkFraction(image))")
        }
        // Many real PDFs crop their pages from an origin that isn't (0, 0): the picture
        // must still be what's circled, not an area shifted by the crop.
        if let page = reader.document?.page(at: 1), let cropped = page.copy() as? PDFPage {
            let media = page.bounds(for: .mediaBox)
            cropped.setBounds(media.insetBy(dx: 40, dy: 60), for: .cropBox)
            let rect = PDFStore.pageSpace(TestPDF.typesetRect.insetBy(dx: -8, dy: -8), on: page)
            let plain = PDFStore.png(of: rect, on: page).flatMap(UIImage.init(data:))
            let shifted = PDFStore.png(of: rect, on: cropped).flatMap(UIImage.init(data:))
            let difference = Self.difference(plain, shifted)
            d.check(difference < 0.02, "a cropped page gives the same picture of the circle: \(difference)")
        }
        let read = await d.wait(5) { !composer.isReading }
        d.check(read && composer.back == "$$\(TestPDF.typesetLaTeX)$$", "the LaTeX goes on the back: \(composer.back)")
        d.check(composer.sources.count == 2, "both circles are remembered as sources")
        d.check(KaTeXCheck.error(TestPDF.typesetLaTeX) == nil && KaTeXCheck.error(#"\mbox{(a)} x"#) != nil,
                "the app's KaTeX check knows what renders")
        d.check(d.exists("Back face"), "the Back side shows the math")
        await d.pause(1)
        await d.snap("read")
        _ = await d.wait(3) { d.isEnabled("PDF Add Card") == true }
        d.check(d.exists("Check Answer") && d.isSelected("Check Answer") == false,
                "math on the back offers Check Answer, off to start")
        await d.press("Check Answer")
        d.check(composer.checksAnswer, "and it can be turned on")
        await d.press("PDF Add Card")
        let card = await d.wait(5) { cards.count == 1 }
        d.check(card && cards.first?.answers.map(\.latex) == [TestPDF.typesetLaTeX],
                "with it on, the card checks answers against the read math: \(cards.first?.answers.map(\.latex) ?? [])")

        // Text mode: math circles are taken as printed text, and nothing is sent.
        await d.press("Circle Reads Text")
        d.check(composer.circleMode == .text, "circles can read as Text")
        reader.debugCircle(TestPDF.typesetRect.insetBy(dx: -8, dy: -8), onPage: 1)
        _ = await d.wait(3) { !composer.front.isEmpty }
        d.check(server.pictures.count == 1 && !composer.front.contains("$$"),
                "in Text mode math is taken as printed text: \(composer.front)")
        await d.press("Clear Side")

        // A reply KaTeX can't render never reaches the card.
        await d.press("Circle Reads Math")
        server.delay = 0
        let goodLaTeX = server.latex
        server.latex = #"\mbox{(a)}\ x"#
        reader.debugCircle(TestPDF.typesetRect.insetBy(dx: -8, dy: -8), onPage: 1)
        _ = await d.wait(5) { server.pictures.count == 2 && !composer.isReading }
        d.check(!composer.front.isEmpty && !composer.front.contains("$$"),
                "unrenderable math isn't put on the card; the printed text is: \(composer.front)")
        d.check(d.exists("Composer: The math there couldn't be read cleanly. Took the printed text instead."),
                "and the composer says why")
        // A five-line block (theorem 2.5 of a real textbook, as Gemini reads it).
        server.latex = #"\begin{gathered} \text{(a)}\quad \mathbf{P} \cdot \mathbf{Q} = \mathbf{Q} \cdot \mathbf{P} \\ \text{(b)}\quad (a\mathbf{P}) \cdot \mathbf{Q} = a(\mathbf{P} \cdot \mathbf{Q}) \\ \text{(c)}\quad \mathbf{P} \cdot (\mathbf{Q} + \mathbf{R}) = \mathbf{P} \cdot \mathbf{Q} + \mathbf{P} \cdot \mathbf{R} \\ \text{(d)}\quad \mathbf{P} \cdot \mathbf{P} = \|\mathbf{P}\|^2 \\ \text{(e)}\quad |\mathbf{P} \cdot \mathbf{Q}| \le \|\mathbf{P}\| \|\mathbf{Q}\| \end{gathered}"#
        await d.press("Clear Side")
        reader.debugCircle(TestPDF.typesetRect.insetBy(dx: -8, dy: -8), onPage: 1)
        _ = await d.wait(5) { server.pictures.count == 3 && !composer.isReading }
        d.check(composer.front.contains(#"\begin{gathered}"#), "a multi-line block goes on the card: \(composer.front.prefix(40))")
        await d.pause(4)
        await d.snap("multi-line")
        server.latex = goodLaTeX
        await d.press("Clear Side")

        // The server is down: the printed text goes on, and the message says why.
        await d.press("Circle Reads Math")
        server.delay = 0
        server.failure = .offline
        reader.debugCircle(TestPDF.typesetRect.insetBy(dx: -8, dy: -8), onPage: 1)
        _ = await d.wait(5) { server.pictures.count == 4 && !composer.isReading }
        d.check(!composer.front.isEmpty && !composer.front.contains("$$"),
                "when the server can't be reached, the printed text is taken: \(composer.front)")
        d.check(d.exists("Composer: Can't reach the math server. Took the printed text instead."),
                "and the composer says why")
        await d.snap("offline")
    }

    /// Circling printed math reads it on the real math server (MathServer.plist).
    private func pdfCardReadMathLive() async {
        guard let reader = await openPDF() else { return }
        guard let server = MathServerClient.configured else { return d.check(false, "MathServer.plist is set up") }
        reader.mathReader = server
        // Make Cards wakes the server (it may be cold); the first circle comes a few
        // seconds later, as when aiming it, and shouldn't wait for the start-up.
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { reader.composer != nil }
        guard let composer = reader.composer else { return d.check(false, "the composer opens") }
        await d.pause(5)
        let start = Date.now
        reader.debugCircle(TestPDF.typesetRect.insetBy(dx: -8, dy: -8), onPage: 1)
        _ = await d.wait(2) { composer.isReading }
        let read = await d.wait(30) { !composer.isReading }
        let seconds = Date.now.timeIntervalSince(start)
        d.check(read && composer.front.hasPrefix("$$"), "the server's LaTeX is on the front: \(composer.front) in \(String(format: "%.1f", seconds)) s")
        d.check(AnswerChecker.matches(CardText.answer(in: composer.front) ?? "", TestPDF.typesetLaTeX, matching: .exact),
                "and it's the equation on the page (\(TestPDF.typesetLaTeX))")
        let latex = CardText.answer(in: composer.front) ?? ""
        d.check(KaTeXCheck.error(latex) == nil, "and it renders on the card: \(KaTeXCheck.error(latex) ?? "ok")")
        await d.pause(1)
        await d.snap("live")
        await d.pause(4)
        await d.snap("live-later")
    }

    /// How different two pictures are: the mean gray difference, 0 (same) to 1.
    private static func difference(_ first: UIImage?, _ second: UIImage?) -> Double {
        func gray(_ image: UIImage?) -> [UInt8]? {
            guard let cg = image?.cgImage else { return nil }
            var pixels = [UInt8](repeating: 255, count: 128 * 64)
            guard let context = CGContext(data: &pixels, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 128,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return nil }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 128, height: 64))
            return pixels
        }
        guard let a = gray(first), let b = gray(second) else { return 1 }
        return Double(zip(a, b).map { abs(Int($0) - Int($1)) }.reduce(0, +)) / Double(a.count * 255)
    }

    /// The share of dark pixels in an image.
    private static func inkFraction(_ image: UIImage) -> Double {
        guard let cg = image.cgImage else { return 0 }
        let width = 256, height = max(1, 256 * cg.height / max(cg.width, 1))
        var pixels = [UInt8](repeating: 255, count: width * height)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return 0 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Double(pixels.filter { $0 < 160 }.count) / Double(pixels.count)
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
        await d.press("Study")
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
        d.check(reader.searchResults.hits.isEmpty && !d.exists("Result ", exact: false), "a missing word finds nothing")
        d.check(d.exists("Not Found"), "and says so")
    }

    private func pdfRenameDelete() async {
        guard await openPDF() != nil, let item = pdfItems.first else { return }
        let set = ProblemSet(title: "Kept")
        context.insert(set)
        let made = Problem(front: "limits", sortIndex: 0)
        made.pdfSource = PDFSource(pdfID: item.id, pageIndex: 0, rect: TestPDF.definitionRect)
        made.set = set
        context.insert(made)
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
        d.check(cards.count == 1 && cards.first?.pdfSource != nil, "cards made from it stay")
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
        await d.press("Study")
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

    /// The eraser removes strokes, one undo step per drag however many it reaches; works on
    /// pages that scroll in later; is saved; and the Pencil double-tap goes to it and back.
    private func pdfErase() async {
        guard let reader = await openPDF() else { return }
        await d.press("Pen Tool")
        _ = await d.wait(5) { reader.debugVisibleCanvasPages.contains(0) }
        var ink = TestInk.drawing(["x=4"])
        ink.transform(using: CGAffineTransform(translationX: 72, y: 300))
        d.check(reader.debugDraw(ink, onPage: 0), "ink is drawn on page 1")
        let total = reader.ink(onPage: 0).strokes.count
        let strokes = { (page: Int) in reader.ink(onPage: page).strokes.count }
        d.check(total >= 3, "several strokes to erase: \(total)")
        d.check(!reader.debugBeginErasing(onPage: 0), "the Pen doesn't erase")

        await d.press("Eraser Tool")
        d.check(reader.tool == .eraser && reader.pdfView.isInMarkupMode, "Eraser works on the pages' ink")
        await d.snap("eraser")
        d.check(reader.debugBeginErasing(onPage: 0), "page 1, already showing, has the eraser")
        reader.debugEraseStroke(onPage: 0)
        await d.pause(0.3)
        reader.debugEraseStroke(onPage: 0)
        let erased = await d.wait(3) { strokes(0) == total - 2 }
        d.check(erased, "one drag erases two strokes: \(strokes(0)) of \(total) left")
        await d.snap("erased")

        await d.press("PDF Undo")
        let undone = await d.wait(3) { strokes(0) == total }
        d.check(undone, "one Undo brings both back: \(strokes(0))")
        await d.press("PDF Redo")
        let redone = await d.wait(3) { strokes(0) == total - 2 }
        d.check(redone, "one Redo erases both again: \(strokes(0))")
        d.check(reader.debugBeginErasing(onPage: 0), "another drag begins")
        reader.debugEraseStroke(onPage: 0)
        _ = await d.wait(3) { strokes(0) == total - 3 }
        await d.press("PDF Undo")
        let separate = await d.wait(3) { strokes(0) == total - 2 }
        d.check(separate, "a second drag is its own step: \(strokes(0))")

        // A page whose canvas is made while the eraser is already picked.
        reader.go(toPage: 3)
        let later = await d.wait(5) { reader.debugVisibleCanvasPages.contains(3) }
        d.check(later && reader.debugBeginErasing(onPage: 3), "a page scrolled to later has the eraser")

        // Double-tap, from each tool and back.
        for tool in [PDFReaderController.Tool.select, .pen, .ask] {
            await d.press("\(tool.title) Tool")
            reader.debugPencilDoubleTap()
            d.check(reader.tool == .eraser, "a double-tap in \(tool.title) picks the eraser")
            reader.debugPencilDoubleTap()
            d.check(reader.tool == tool, "another goes back to \(tool.title)")
        }
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { d.exists("Composer Write") }
        await d.press("Composer Write")
        await d.pause(0.5)
        reader.debugPencilDoubleTap()
        d.check(reader.tool == .circle, "with the card's writing page open, a double-tap is that page's")
        await d.press("Composer Write")
        await d.pause(0.5)
        reader.debugPencilDoubleTap()
        d.check(reader.tool == .eraser, "with it closed, the reader's again")
        reader.closeComposer()
        reader.debugPencilDoubleTap()
        d.check(reader.tool == .select, "after the card is closed it doesn't go back to Circle")

        // Saved.
        await d.pause(1.5)
        if let item = pdfItems.first {
            let fresh = PDFReaderController(item: item, context: context)
            d.check(fresh.ink(onPage: 0).strokes.count == total - 2, "a fresh reader has the erased ink gone, the rest kept")
            fresh.close()
        }
    }

    /// The lookup interface itself (contents, pages, search), then Contents, printed page
    /// numbers, and the results list in the reader.
    private func pdfBook() async {
        guard let reader = await openPDF("Linear Algebra") else { return }
        let book: any BookLookup = reader.book
        do {
            let outline = try await book.outline()
            d.check(outline.map(\.title) == ["Preface", "Chapter 1 Vectors", "1.1 Products", "Chapter 2 Matrices"]
                    && outline.map(\.depth) == [0, 0, 1, 0], "the book's own contents: \(outline.map(\.title))")
            d.check(outline.map { $0.page?.short } == ["i", "1", "2", "3"], "with printed pages: \(outline.map { $0.page?.short ?? "-" })")
            let page = try await book.page(at: 3)
            d.check(page.number.index == 3 && page.number.printed == "2" && page.text?.contains("Take the cross") == true,
                    "a page's text and both its numbers: \(page.number)")
            let picture = UIImage(data: page.picture)
            d.check((picture?.size.height ?? 0) > 1500, "and a sharp picture: \(picture?.size ?? .zero)")
            let scan = try await book.page(at: 1)
            d.check(scan.text == nil && UIImage(data: scan.picture) != nil && scan.textOrNote.contains("no text"),
                    "a scanned page gives its picture and says there's no text")
            let found = try await book.search("cross product", limit: 10)
            d.check(found.total == 1 && found.hits.first?.page.printed == "2" && found.pagesWithoutText == 1,
                    "search finds a phrase over a line break: \(found.hits.map(\.snippet))")
            let vectors = try await book.search("vector", limit: 2)
            d.check(vectors.hits.count == 2 && vectors.total == 4, "the limit keeps the total: \(vectors.hits.count) of \(vectors.total)")
            do {
                _ = try await book.page(at: 9)
                d.check(false, "a page past the end is an error")
            } catch {
                d.check(error as? BookLookupError == .noSuchPage(index: 9, pageCount: 5), "a page past the end is an error")
            }
        } catch {
            d.check(false, "the book can be looked up: \(error)")
        }
        let missing = PDFBook(url: URL(filePath: "/nowhere.pdf"))
        let failed = (try? await missing.outline()) == nil
        d.check(failed, "a missing file is an error, not an empty book")

        d.check(d.exists("Page i (1 of 5)"), "the reader shows the printed number")
        await d.press("Show Contents")
        let listed = await d.wait(5) { d.exists("Section: 1.1 Products") }
        d.check(listed, "Contents lists the sections")
        d.check(d.isSelected("Section: Preface") == true, "marking the one being read")
        await d.pause(0.7)
        await d.snap("contents")
        await d.press("Section: 1.1 Products")
        let moved = await d.wait(5) { d.exists("Page 2 (4 of 5)") && !d.exists("Close Contents") }
        d.check(moved, "tapping one goes there: \(reader.currentPageText)")

        await d.type("vector", into: "Search PDF")
        await d.press("Run Search")
        let started = await d.wait(5) { d.exists("Result 3 of 4") }
        d.check(started, "search starts from the page being read: \(reader.searchIndex + 1)")
        await d.press("Show All Results")
        _ = await d.wait(5) { d.exists("Close Results") }
        await d.pause(0.7)
        await d.snap("results")
        d.check(d.exists("Found 3", exact: false) && reader.searchNote == "1 page has no text and wasn't searched.", "all are listed, and what wasn't searched")
        await d.press("Found 1", exact: false)
        let went = await d.wait(5) { reader.currentPage == 2 && !d.exists("Close Results") }
        d.check(went, "tapping one goes to it: \(reader.currentPageText)")
        d.check(reader.pdfView.highlightedSelections?.count == 4 - 1, "results near the page are highlighted: \(reader.pdfView.highlightedSelections?.count ?? 0)")
        await d.pause(0.7)
        await d.snap("found")

        guard let plain = await openPDF("Calculus") else { return }
        await d.press("Show Contents")
        let none = await d.wait(5) { d.exists("No Contents") }
        d.check(none, "a PDF without contents says so")
        d.check(plain.currentPageText == "Page 1 of 5", "and has one number per page")
    }

    /// Talking to Claude beside the page: connecting, what each message carries, the typeset
    /// reply, stopping, failures, and that it's all still there later.
    private func pdfChat() async {
        guard let reader = await openPDF("Linear Algebra") else { return }
        if d.exists("Close Claude") { await d.press("Close Claude") }
        reader.go(toPage: 3)
        await d.pause(0.5)
        let chat = reader.chat
        func sent(_ index: Int) -> [JSONValue] { StandInClaude.bodies[safe: index]?["messages"]?.array ?? [] }
        func kinds(_ message: JSONValue?) -> [String] { message?["content"]?.array?.compactMap { $0["type"]?.string } ?? [] }
        func words(_ message: JSONValue?) -> String { message?["content"]?.array?.compactMap { $0["text"]?.string }.joined(separator: "\n") ?? "" }
        func ask(_ text: String) async {
            await d.type(text, into: "Ask Claude")
            _ = await d.wait(3) { d.isEnabled("Send to Claude") == true }
            await d.press("Send to Claude")
        }
        func done() async -> Bool { await d.wait(15) { !chat.isReplying } }
        func onPage(_ script: String) async -> String {
            (try? await chat.page?.callJavaScript("return String(\(script))")) as? String ?? "-"
        }

        await d.press("Open Claude")
        let asks = await d.wait(5) { d.exists("Connect Claude") }
        d.check(asks && !d.exists("Send to Claude"), "without a key it asks to connect")
        await d.pause(1)
        d.check(reader.currentPage == 3, "opening it keeps the page: \(reader.currentPage + 1)")
        await d.snap("connect")
        await d.type("sk-ant-wrong", into: "Claude API Key")
        await d.press("Connect Claude")
        let refused = await d.wait(5) { d.exists("Connect Problem: Anthropic didn't accept this API key.") }
        d.check(refused && ClaudeAccount.shared.key == nil, "a wrong key says so and isn't kept")
        await d.type(" \(StandInClaude.goodKey)\n", into: "Claude API Key")
        await d.press("Connect Claude")
        let connected = await d.wait(5) { d.exists("Ask Claude", exact: false) || ClaudeAccount.shared.isConnected }
        d.check(connected && ClaudeAccount.shared.key == StandInClaude.goodKey, "a good one connects, without stray spaces")
        await d.pause(0.7)
        await d.snap("empty")

        StandInClaude.answer = """
            The **cross product** of $\\mathbf{P}$ and $\\mathbf{Q}$ gives a vector *perpendicular* to both, with length

            $$\\|\\mathbf{P}\\times\\mathbf{Q}\\| = \\|\\mathbf{P}\\|\\,\\|\\mathbf{Q}\\|\\sin\\alpha$$

            - It's zero when they're parallel.
            - Swapping them flips its sign.

            <img src=x onerror="window.hacked=1"> costs $5 or $6.
            """
        await ask("What does the cross product give?")
        let replied = await done()
        d.check(replied && chat.entries.count == 2 && chat.problem == nil, "Claude replies: \(chat.problem ?? "no problem")")
        d.check(chat.entries.last?.text == StandInClaude.answer, "the whole reply is kept")
        let headers = StandInClaude.headers.first ?? [:]
        d.check(headers["x-api-key"] == StandInClaude.goodKey && headers["anthropic-version"] == "2026-10-21", "it's sent with the key")
        d.check(kinds(sent(0).first) == ["image", "text", "text"], "with the page's picture: \(kinds(sent(0).first))")
        for piece in ["Linear Algebra", "Page 2 (4 of 5)", "1.1 Products", "product of two vec-", "What does the cross product give?"] {
            d.check(words(sent(0).first).contains(piece), "the message has: \(piece)")
        }
        _ = await d.wait(5) { chat.page != nil }
        await d.pause(1)
        let shown = await onPage("[document.querySelectorAll('.katex').length, document.querySelectorAll('.katex-display').length, document.querySelectorAll('.b li').length, document.querySelectorAll('.b strong').length, document.querySelectorAll('.b em').length, document.querySelectorAll('.bad, img').length, window.hacked]")
        d.check(shown == "3,1,2,1,1,0,", "typeset, with nothing it says run as code: \(shown)")
        let prices = await onPage("document.getElementById('chat').textContent.includes('costs $5 or $6.')")
        d.check(prices == "true", "prices aren't math")
        await d.snap("reply")

        await ask("And if they're parallel?")
        _ = await done()
        d.check(sent(1).count == 3 && sent(1).first == sent(0).first, "the next message carries the conversation, unchanged")
        d.check(sent(1)[safe: 1]?["content"]?.array?.first?["signature"]?.string == "signed", "with Claude's thinking as it came")
        d.check(kinds(sent(1).last) == ["text", "text"], "the same page's picture isn't sent twice")

        reader.go(toPage: 1)
        _ = await d.wait(5) { reader.currentPage == 1 }
        await ask("And this page?")
        _ = await done()
        d.check(kinds(sent(2).last) == ["image", "text", "text"] && words(sent(2).last).contains("no text"), "a new page goes with its picture")

        reader.go(toPage: 3)
        await d.press("Pen Tool")
        _ = await d.wait(5) { reader.debugVisibleCanvasPages.contains(3) }
        d.check(reader.debugDraw(TestInk.drawing(["x=4"]), onPage: 3), "there's handwriting on the page")
        await ask("Without my writing")
        _ = await done()
        d.check(kinds(sent(3).last) == ["text", "text"], "handwriting stays out")
        await d.press("Include Writing in Chat")
        await ask("With my writing")
        _ = await done()
        d.check(kinds(sent(4).last) == ["image", "text", "text"] && words(sent(4).last).contains("reader's own"), "until it's included")

        StandInClaude.failures = [529, 529]
        await ask("Busy twice?")
        _ = await done()
        d.check(chat.problem == nil && chat.entries.last?.isFromClaude == true, "busy twice is waited out")
        let before = chat.entries.count
        StandInClaude.failures = [400]
        await ask("Will this fail?")
        _ = await done()
        d.check(d.exists("Try Again") && chat.entries.count == before + 1, "a failure keeps the message and offers Try Again: \(chat.problem ?? "-")")
        await d.snap("failed")
        StandInClaude.cutsOff = true
        await d.press("Try Again")
        _ = await done()
        d.check(chat.problem == "The reply was cut off." && chat.entries.count == before + 1, "half a reply isn't passed off as whole")
        await d.press("Try Again")
        _ = await done()
        d.check(chat.problem == nil && chat.entries.count == before + 2, "trying again gets the reply")

        StandInClaude.delay = 0.25
        await ask("Say a lot")
        _ = await d.wait(10) { (chat.entries.last?.text.count ?? 0) > 30 && chat.isReplying }
        await d.press("Stop Reply")
        _ = await done()
        d.check(chat.entries.last?.note == "Stopped" && (chat.entries.last?.text.count ?? 0) > 30, "Stop keeps what was said")
        StandInClaude.delay = 2
        await ask("Never mind")
        _ = await d.wait(5) { chat.entries.last?.isStreaming == true }
        await d.press("Stop Reply")
        _ = await done()
        d.check(chat.draft == "Never mind" && chat.entries.last?.note == "Stopped", "stopped before a word, the message goes back to the field")
        StandInClaude.delay = 0.01
        chat.draft = ""

        if let item = pdfItems.first(where: { $0.title == "Linear Algebra" }) {
            let fresh = PDFReaderController(item: item, context: context)
            d.check(fresh.chat.entries == chat.entries && fresh.chat.includesWriting, "opened again, the conversation is still there")
            fresh.close()
        }
        StandInClaude.answer = TestPDF.longAnswer
        StandInClaude.delay = 0.03
        await ask("Tell me everything")
        _ = await d.wait(10) { (chat.entries.last?.text.count ?? 0) > 200 && chat.isReplying }
        let top = "Math.round([...document.querySelectorAll('.me')].pop().getBoundingClientRect().top)"
        let early = await onPage(top)
        await d.snap("streaming")
        _ = await done()
        await d.pause(0.5)
        let late = await onPage(top)
        d.check(early == late && abs((Int(early) ?? 0) - 12) <= 1, "a long answer grows under its question, which stays at the top: \(early), \(late)")
        let copies = await onPage("document.querySelectorAll('.copy').length === document.querySelectorAll('.claude').length")
        d.check(copies == "true", "every finished reply can be copied")
        let equations = await onPage("[...document.querySelectorAll('.claude:last-child .katex-display')].every(m => m.scrollWidth <= m.clientWidth + 1 || m.classList.contains('wide'))")
        d.check(equations == "true", "a wide equation fits or shows that it scrolls")
        StandInClaude.delay = 0.01

        await d.press("New Conversation")
        d.check(chat.entries.isEmpty && !chat.includesWriting && chat.conversations.count == 1, "a new one starts empty; the old one stays")
        await ask("Fresh start")
        _ = await done()
        d.check(sent(StandInClaude.bodies.count - 1).count == 1 && chat.conversations.count == 2, "and sends nothing from before")
        await d.press("New Conversation")
        _ = await d.wait(3) { d.exists("Suggestion: Explain") }
        await d.press("Suggestion: Explain")
        _ = await done()
        d.check(chat.entries.first?.text == "Explain this page." && chat.entries.count == 2, "a suggestion asks with one tap")
        await d.press("Show Conversations")
        await d.pause(1)
        await d.snap("conversations")
        await d.press("Delete Conversation")
        await d.press("New Conversation")
        chat.show(chat.conversations.first)
        await d.press("Delete Conversation")
        d.check(chat.conversations.count == 1 && chat.entries.isEmpty, "one can be deleted")

        await d.press("Close Claude")
        let closed = await d.wait(5) { d.exists("Open Claude") }
        d.check(closed, "Close gives the page its room back")
        await d.press("Settings")
        _ = await d.wait(5) { d.exists("Disconnect Claude") }
        await d.snap("settings")
        await d.press("Disconnect Claude")
        d.check(ClaudeAccount.shared.key == nil, "Disconnect removes the key")
        await d.press("Notes")
        _ = await d.wait(5) { d.exists("Delete This PDF") }
        await d.press("Delete This PDF")
        _ = await d.wait(5) { d.exists("Confirm Delete PDF") }
        await d.press("Confirm Delete PDF")
        let gone = await d.wait(5) { ((try? context.fetchCount(FetchDescriptor<ChatMessage>())) ?? -1) == 0 }
        d.check(gone, "deleting the PDF deletes its conversations")
    }

    private var storedMarks: [PDFMark] { (try? context.fetch(FetchDescriptor<PDFMark>())) ?? [] }

    /// Highlighting selected text, also across pages: drawn, redrawing only its pages,
    /// undoable, listed, jumped to, deleted, and kept.
    private func pdfHighlight() async {
        guard let reader = await openPDF() else { return }
        d.check(!d.exists("Highlight Selection"), "no Highlight button without a selection")
        d.check(reader.debugSelect(TestPDF.searchWord), "a word on page 3 is selected")
        _ = await d.wait(3) { d.exists("Highlight Selection") }
        await d.snap("selection")
        await d.press("Highlight Selection")
        d.check(reader.marks.count == 1 && reader.marks[0].text == TestPDF.searchWord && reader.marks[0].pageIndex == 2,
                "its text and page are kept: \(reader.marks.map(\.text))")
        d.check(reader.markCounts.highlights == 1, "it's drawn on the page")
        d.check(reader.lastRedrawnPages == [2], "only page 3 is redrawn: \(reader.lastRedrawnPages)")
        d.check(TestPDF.searchRect.insetBy(dx: -4, dy: -4).contains(reader.marks[0].bounds), "over the word: \(reader.marks[0].bounds)")
        d.check(reader.selectedText == nil, "the selection is cleared")
        d.check(storedMarks.count == 1 && storedMarks.first?.pdf?.id == reader.item.id, "it's saved with its PDF")

        d.check(reader.debugSelect(fromPage: 0, throughPage: 1), "text across pages 1 and 2 is selected")
        _ = await d.wait(3) { d.exists("Highlight Selection") }
        await d.press("Highlight Selection")
        d.check(reader.marks.map(\.pageIndex) == [0, 1, 2], "one mark for each page, in page order: \(reader.marks.map(\.pageIndex))")
        d.check(reader.lastRedrawnPages == [0, 1], "page 3 is left alone: \(reader.lastRedrawnPages)")
        d.check((reader.marks.first?.areas.count ?? 0) == 2, "one area per line: \(reader.marks.first?.areas.count ?? 0)")
        d.check(reader.marks.first?.text.contains(TestPDF.definition) == true && reader.marks.first?.text.contains("page 2") == false,
                "each with its own page's text: \(reader.marks.first?.text ?? "-")")
        reader.go(toPage: 0)
        await d.pause(0.7)
        await d.snap("highlighted")
        await d.press("PDF Undo")
        d.check(reader.marks.count == 1 && storedMarks.count == 1, "one Undo takes both off: \(reader.marks.count)")
        await d.press("PDF Redo")
        d.check(reader.marks.count == 3 && storedMarks.count == 3, "one Redo brings both back: \(reader.marks.count)")
        reader.refreshMarks()
        d.check(reader.lastRedrawnPages.isEmpty, "nothing changed, nothing redrawn")

        await d.press("Show Marks")
        let listed = await d.wait(5) { d.exists("Mark: \(TestPDF.searchWord)") }
        d.check(listed, "the list has the highlight")
        await d.pause(0.7)
        await d.snap("list")
        await d.press("Mark: \(TestPDF.searchWord)")
        let jumped = await d.wait(5) { reader.currentPage == 2 && !d.exists("Close Marks") }
        d.check(jumped, "tapping it closes the list and goes to page 3: page \(reader.currentPage + 1)")
        await d.pause(0.7)
        d.check(reader.pdfView.visiblePages.contains { reader.document?.index(for: $0) == 2 }, "page 3 is on screen")
        await d.snap("jumped")

        await d.press("Show Marks")
        _ = await d.wait(5) { d.exists("Delete Mark: \(TestPDF.searchWord)") }
        await d.press("Delete Mark: \(TestPDF.searchWord)")
        d.check(reader.marks.count == 2 && storedMarks.count == 2
                && reader.markCounts.highlights == reader.marks.map(\.areas.count).reduce(0, +), "Delete takes it off the page and out of the store")
        await d.press("Close Marks")
        _ = await d.wait(3) { !d.exists("Close Marks") }
        await d.press("PDF Undo")
        d.check(reader.marks.last?.text == TestPDF.searchWord && storedMarks.count == 3, "Undo brings it back")

        if let item = pdfItems.first {
            let fresh = PDFReaderController(item: item, context: context)
            d.check(fresh.marks == reader.marks && fresh.markCounts == reader.markCounts, "a fresh reader shows the same marks")
            fresh.close()
        }
        await d.press("Delete This PDF")
        _ = await d.wait(5) { d.exists("Confirm Delete PDF") }
        await d.press("Confirm Delete PDF")
        let gone = await d.wait(5) { pdfItems.isEmpty && storedMarks.isEmpty }
        d.check(gone, "deleting the PDF deletes its marks: \(storedMarks.count) left")
    }

    private var storedPostils: [Postil] { (try? context.fetch(FetchDescriptor<Postil>())) ?? [] }

    /// Little notes linked to selected text or to a page: made, typed and written, drawn on
    /// the page, listed for the book, changed, undone, and deleted with the PDF.
    private func pdfPostil() async {
        guard let reader = await openPDF("Linear Algebra") else { return }
        for close in ["Close Claude", "Close Postils"] where d.exists(close) { await d.press(close) }
        reader.go(toPage: 3)
        await d.pause(0.7)

        // On the page.
        await d.press("Make Postil")
        let opened = await d.wait(5) { d.exists("Postil Done") }
        d.check(opened, "Make Postil opens one beside the page")
        d.check(reader.postilEditor?.pageIndex == 3 && reader.postilEditor?.areas.isEmpty == true, "with nothing selected it's on the page being read")
        d.check(reader.postilMarkerCount == 1, "its marker shows right away: \(reader.postilMarkerCount)")
        await d.press("Postil Done")
        let closed = await d.wait(3) { d.exists("Open Postils") }
        d.check(closed, "Done closes the panel it opened")
        d.check(reader.postils.isEmpty && storedPostils.isEmpty && !reader.canUndo && reader.postilMarkerCount == 0, "an empty one is never made")

        await d.press("Make Postil")
        _ = await d.wait(5) { d.exists("Postil Done") }
        await d.type("Review before the exam: $x^2$", into: "Postil Text")
        let autosaved = await d.wait(4) { storedPostils.first?.text == "Review before the exam: $x^2$" }
        d.check(autosaved, "it's saved while it's open")
        d.check(!reader.canUndo, "without a step to undo yet")
        await d.press("Postil Done")
        d.check(reader.postils.count == 1 && storedPostils.first?.pdf?.id == reader.item.id, "it's kept with its book")

        // On selected text, written by hand.
        d.check(reader.debugSelect("product of two"), "text is selected")
        _ = await d.wait(3) { d.exists("Postil on Selection") }
        await d.pause(0.5)
        await d.snap("selection")
        await d.press("Postil on Selection")
        _ = await d.wait(5) { d.exists("Postil Done") }
        guard let editor = reader.postilEditor else { return d.check(false, "a postil opens on the selection") }
        d.check(editor.quote.lowercased() == "product of two" && editor.areas.count == 1, "it's linked to the text: \(editor.quote)")
        d.check(reader.selectedText == nil, "the selection is cleared")
        let linkedPage = editor.pageIndex
        editor.page.drawing = TestInk.drawing(["x=4"])
        let read = await d.wait(20) { !editor.reading.isEmpty && !editor.isReading }
        d.check(read, "its handwriting is read: \(editor.reading)")
        await d.pause(0.7)
        await d.snap("writing")
        await d.press("Postil Done")
        let linked = reader.postils.first { $0.id == editor.id }
        d.check(linked?.drawingData.isEmpty == false && linked?.reading == editor.reading, "ink and reading are kept")
        await d.pause(0.7)
        await d.snap("markers")

        // The list.
        await d.press("Open Postils")
        let listed = await d.wait(5) { d.exists("Postil: Review", exact: false) && d.exists("Postil: \(linked?.title ?? "-")") }
        d.check(listed, "the panel lists the book's postils")
        await d.pause(1)
        await d.snap("list")
        reader.go(toPage: 0)
        await d.pause(0.5)
        await d.press("Postil: \(linked?.title ?? "-")")
        let jumped = await d.wait(5) { reader.currentPage == linkedPage && reader.postilEditor?.id == editor.id }
        d.check(jumped, "tapping one opens it and goes to its page: \(reader.currentPage + 1)")
        d.check(reader.postilEditor?.page.drawing.strokes.isEmpty == false, "with its handwriting")
        await d.pause(1)
        await d.snap("opened")
        await d.type("See page 2", into: "Postil Text")
        await d.press("Postil Done")
        d.check(d.exists("Close Postils"), "Done goes back to the list")
        d.check(storedPostils.first { $0.id == editor.id }?.text == "See page 2", "the change is kept")
        await d.press("PDF Undo")
        d.check(reader.postils.first { $0.id == editor.id }?.text == "", "Undo takes back the change, all at once")
        await d.press("PDF Redo")
        d.check(reader.postils.first { $0.id == editor.id }?.text == "See page 2", "Redo puts it back")

        // Closed in a hurry, it's still read.
        await d.press("Make Postil")
        _ = await d.wait(5) { d.exists("Postil Done") }
        let quick = reader.postilEditor
        quick?.page.drawing = TestInk.drawing(["x=4"])
        await d.press("Postil Done")
        let late = await d.wait(20) { storedPostils.first { $0.id == quick?.id }?.reading.isEmpty == false }
        d.check(late, "handwriting is read after Done too")

        // Claude comes in beside it.
        await d.press("Make Postil")
        _ = await d.wait(5) { d.exists("Postil Done") }
        await d.type("Ask about this", into: "Postil Text")
        d.check(reader.debugSelect("product of two"), "text is selected meanwhile")
        _ = await d.wait(3) { d.exists("Ask About Selection") }
        await d.press("Ask About Selection")
        let beside = await d.wait(5) { d.exists("Close Claude") && d.exists("Postil Done") }
        d.check(beside, "asking Claude keeps the postil open beside it")
        await d.press("Postil Done")
        d.check(storedPostils.contains { $0.text == "Ask about this" }, "and it's kept")
        await d.press("Close Claude")
        if d.exists("Open Postils") { await d.press("Open Postils") }
        _ = await d.wait(5) { d.exists("Delete Postil: Ask about this") }
        let count = reader.postils.count
        await d.press("Delete Postil: Ask about this")
        d.check(reader.postils.count == count - 1 && storedPostils.count == count - 1, "Delete takes it out of the store")
        await d.press("PDF Undo")
        d.check(reader.postils.count == count && storedPostils.count == count, "Undo brings it back")

        if let item = pdfItems.first(where: { $0.title == "Linear Algebra" }) {
            let fresh = PDFReaderController(item: item, context: context)
            d.check(fresh.postils.map(\.id) == reader.postils.map(\.id) && fresh.postilMarkerCount == reader.postilMarkerCount,
                    "a fresh reader shows the same postils")
            fresh.close()
        }
        await d.press("Delete This PDF")
        _ = await d.wait(5) { d.exists("Confirm Delete PDF") }
        await d.press("Confirm Delete PDF")
        let gone = await d.wait(5) { storedPostils.isEmpty }
        d.check(gone, "deleting the PDF deletes its postils: \(storedPostils.count) left")
    }

    /// Claude sees the postils, and makes, changes and deletes postils and cards.
    private func pdfTools() async {
        guard let reader = await openPDF("Linear Algebra") else { return }
        try? await ClaudeAccount.shared.connect(StandInClaude.goodKey)
        reader.go(toPage: 3)
        await d.pause(0.7)
        let chat = reader.chat
        var cards: [Problem] { (try? context.fetch(FetchDescriptor<Problem>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? [] }
        func last() -> JSONValue? { StandInClaude.bodies.last?["messages"]?.array?.last }
        func kinds(_ message: JSONValue?) -> [String] { message?["content"]?.array?.compactMap { $0["type"]?.string } ?? [] }
        func words(_ message: JSONValue?) -> String { message?["content"]?.array?.compactMap { $0["text"]?.string ?? $0["content"]?.string }.joined(separator: "\n") ?? "" }
        func ask(_ text: String, using calls: [[JSONValue]] = [], finishes: Bool = true) async {
            StandInClaude.calls = calls
            StandInClaude.answer = "Done: $x^2$."
            await d.type(text, into: "Ask Claude")
            _ = await d.wait(3) { d.isEnabled("Send to Claude") == true }
            await d.press("Send to Claude")
            if finishes { _ = await d.wait(15) { !chat.isReplying } }
        }
        func call(_ name: String, _ input: JSONValue) -> JSONValue { ["name": .string(name), "input": input] }

        // What it sees.
        d.check(reader.debugSelect("product of two"), "text is selected")
        await d.press("Make Postil")
        _ = await d.wait(5) { d.exists("Postil Done") }
        await d.type("Is this $P \\times Q$?", into: "Postil Text")
        guard let editor = reader.postilEditor else { return d.check(false, "a postil opens") }
        editor.page.drawing = TestInk.drawing(["x=4"])
        _ = await d.wait(20) { !editor.reading.isEmpty && !editor.isReading }
        await d.press("Open Claude")
        await ask("What's on this page?")
        d.check(kinds(last()) == ["image", "text", "text"] && !words(last()).contains("postil"), "an open postil doesn't go by itself: \(kinds(last()))")
        await d.press("New Conversation")
        await d.press("Ask Claude From Postils")
        d.check(chat.postils == [editor.id], "asking from a postil attaches it")
        _ = await d.wait(5) { d.exists("Suggestion: Check This") }
        await d.pause(1)
        await d.snap("three")
        await ask("Am I right?")
        d.check(chat.problem == nil, "Claude replies: \(chat.problem ?? "ok")")
        d.check(kinds(last()) == ["image", "image", "text", "text"], "the page and the handwriting go as pictures: \(kinds(last()))")
        for piece in ["product of two", "P \\times Q", "attached this postil", "see picture 2", ReaderTools.shortID(editor.id)] {
            d.check(words(last()).contains(piece), "the message has: \(piece)")
        }
        d.check(StandInClaude.bodies.last?["tools"]?.array?.count == 8, "Claude has its tools")
        d.check(chat.entries.first?.note == "Page 2 · 1 postil", "the message says one went along: \(chat.entries.first?.note ?? "-")")
        await ask("And again?")
        d.check(chat.postils.isEmpty && kinds(last()) == ["text", "text"] && !words(last()).contains("postil"), "the next message goes without it")
        await d.press("Attach Postils")
        let listed = await d.wait(5) { d.exists("Attach: Is this", exact: false) }
        d.check(listed, "the paperclip lists the postils")
        await d.press("Attach: Is this", exact: false)
        await d.pause(1)
        await d.snap("picker")
        await d.press("Done Attaching")
        _ = await d.wait(5) { !d.exists("Done Attaching") }
        await d.pause(0.7)
        await d.snap("attached")
        d.check(chat.postils == [editor.id] && d.exists("Remove Chat Postil", exact: false), "picking one attaches it")
        await ask("This one?")
        d.check(kinds(last()) == ["text", "text"] && words(last()).contains("picture is earlier"), "its picture isn't sent twice: \(kinds(last()))")
        await d.press("Ask Claude From Postils")
        await d.press("Remove Chat Postil", exact: false)
        d.check(chat.postils.isEmpty, "and it can be taken off")

        // Cards.
        await ask("Make two cards", using: [[call("find_cards", [:])], [call("create_cards", ["cards": [
            ["front": "What is $P \\times Q$?", "back": "$$PQ\\sin\\alpha$$", "position": 4], ["front": "Parallel?", "back": "Zero"]]])]])
        d.check(cards.map(\.front) == ["What is $P \\times Q$?", "Parallel?"], "Claude makes cards: \(cards.map(\.front))")
        d.check(cards.first?.pdfSource?.pageIndex == 3 && cards.first?.set != nil, "from this page, in the book's set")
        d.check(kinds(last()) == ["tool_result"], "what came of it goes back")
        d.check(chat.entries.filter(\.isAction).map(\.note) == ["Made 2 cards in \(cards.first?.set?.title ?? "-")"], "the conversation says so: \(chat.entries.filter(\.isAction).map(\.note))")
        await d.pause(1)
        await d.snap("made")
        let first = ReaderTools.shortID(cards.first?.id ?? UUID())
        await ask("Broken math", using: [[call("update_cards", ["cards": [["id": .string(first), "back": "$\\frac{1$"]]])]])
        d.check(cards.first?.back == "$$PQ\\sin\\alpha$$" && words(last()).contains("can't render"), "math that won't render is refused")
        await ask("Fix it", using: [[call("update_cards", ["cards": [["id": .string(first), "back": "A vector"]]])]])
        d.check(cards.first?.back == "A vector" && cards.first?.front.hasPrefix("What") == true, "a card's back is changed, its front kept")
        await d.press("PDF Undo")
        d.check(cards.first?.back == "$$PQ\\sin\\alpha$$", "Undo takes the change back")
        await d.press("PDF Undo")
        d.check(cards.isEmpty, "and then the cards")
        await d.press("PDF Redo")
        d.check(cards.count == 2, "Redo makes them again")

        // Deleting asks.
        let ids = cards.map { JSONValue.string(ReaderTools.shortID($0.id)) }
        await ask("Delete them", using: [[call("delete_cards", ["ids": .array(ids)])]], finishes: false)
        let asked = await d.wait(10) { d.exists("Let Claude Delete") }
        d.check(asked && cards.count == 2 && chat.deletion?.details.title == "Delete 2 cards?", "deleting waits for a yes")
        await d.pause(0.7)
        await d.snap("delete")
        await d.press("Keep From Claude")
        _ = await d.wait(15) { !chat.isReplying }
        d.check(cards.count == 2 && words(last()).contains("said no"), "no keeps them, and Claude is told")
        await ask("Really", using: [[call("delete_cards", ["ids": .array(ids)])]], finishes: false)
        _ = await d.wait(10) { d.exists("Let Claude Delete") }
        await d.press("Stop Reply")
        _ = await d.wait(5) { !chat.isReplying }
        d.check(cards.count == 2 && chat.deletion == nil && chat.draft == "Really", "Stop is a no too")
        chat.draft = ""
        await ask("Yes, delete", using: [[call("delete_cards", ["ids": .array(ids)])]], finishes: false)
        _ = await d.wait(10) { d.exists("Let Claude Delete") }
        await d.press("Let Claude Delete")
        _ = await d.wait(15) { !chat.isReplying }
        d.check(cards.isEmpty, "yes deletes them")

        // Postils.
        let open = JSONValue.string(ReaderTools.shortID(editor.id))
        await ask("Postils", using: [[
            call("update_postils", ["postils": [["id": open, "text": "Yes: $P \\times Q$"]]]),
            call("create_postils", ["postils": [["text": "See the figure", "quote": "Take the cross product", "position": 4],
                                                ["text": "On this page", "quote": "not there"]]])]])
        d.check(reader.postilEditor?.text == "Yes: $P \\times Q$" && reader.postilEditor?.page.drawing.strokes.isEmpty == false,
                "the open postil shows what Claude wrote, with its handwriting")
        let made = reader.postils.first { $0.text == "See the figure" }
        d.check(made?.areas.count == 2, "a new one is linked to its words, over two lines: \(made?.quote ?? "-")")
        d.check(reader.postils.first { $0.text == "On this page" }?.areas.isEmpty == true && words(last()).contains("weren't found"), "or to the page when they aren't there")
        await ask("Remove one", using: [[call("delete_postils", ["ids": [.string(ReaderTools.shortID(made?.id ?? UUID()))]])]], finishes: false)
        _ = await d.wait(10) { d.exists("Let Claude Delete") }
        await d.press("Let Claude Delete")
        _ = await d.wait(15) { !chat.isReplying }
        d.check(storedPostils.count == 2, "a postil is deleted after a yes: \(storedPostils.count)")
        await d.press("PDF Undo")
        d.check(storedPostils.count == 3, "and Undo brings it back")

        await ask("Look them up", using: [[call("find_postils", [:])]])
        let messages = StandInClaude.bodies.last?["messages"]?.array ?? []
        d.check(words(last()).contains("See the figure"), "asked to, Claude can look them up")
        let results = messages.flatMap { $0["content"]?.array ?? [] }
        let used = results.filter { $0["type"] == "tool_use" }.count, answered = results.filter { $0["type"] == "tool_result" }.count
        d.check(used == answered && used > 8, "every tool use has its result: \(used), \(answered)")
        await d.pause(1)
        let order = (try? await chat.page?.callJavaScript("return [...document.querySelectorAll('.m')].pop().className")) as? String
        d.check(order == "m claude", "the answer comes last: \(order ?? "-")")
        await d.snap("end")
    }

    /// The book, its postils and Claude in every arrangement, and each in full screen.
    private func pdfWorkspace() async {
        guard let reader = await openPDF("Linear Algebra") else { return }
        try? await ClaudeAccount.shared.connect(StandInClaude.goodKey)
        reader.go(toPage: 3)
        for (quote, text) in [("product of two", "Order matters: $P \\times Q = -Q \\times P$"), ("Products", "Compare with the dot product")] {
            _ = reader.debugSelect(quote)
            await d.press("Make Postil")
            _ = await d.wait(5) { d.exists("Postil Done") }
            await d.type(text, into: "Postil Text")
            await d.press("Postil Done")
        }
        d.check(!d.exists("Close Postils") && reader.currentPage == 3, "the book is alone again, on its page")
        await d.press("Open Postils")
        await d.press("Open Claude")
        let all = await d.wait(5) { d.exists("Close Postils") && d.exists("Close Claude") }
        d.check(all, "all three show")
        await d.pause(1)
        await d.snap("all")
        await d.press("Arrange Stacked")
        await d.pause(1)
        await d.snap("stacked")
        d.check(reader.pdfView.bounds.width > 700, "stacked, the book has the whole width: \(reader.pdfView.bounds.width)")
        await d.press("Swap Sides")
        await d.pause(1)
        await d.snap("swapped")
        await d.press("Swap Sides")
        await d.press("Arrange Automatic")

        await d.press("Postils Full Screen")
        let full = await d.wait(5) { d.exists("Exit Full Screen (Postils)") && !d.exists("Close Claude") }
        d.check(full, "the postils go full screen")
        await d.press("Postil: Compare with the dot product")
        await d.pause(1)
        await d.snap("postils-full")
        d.check(d.exists("Postil Done") && d.exists("Postil: Order", exact: false), "with the list and the open one side by side")
        await d.press("Ask Claude From Postils")
        _ = await d.wait(5) { d.exists("Suggestion: Check This") }
        await d.pause(1)
        await d.snap("postils-claude")
        d.check(d.exists("Exit Full Screen (Claude)") && d.exists("Chat Page: 2"), "Claude comes in beside them, about the open postil's page")
        await d.press("Exit Full Screen (Claude)")
        let back = await d.wait(5) { d.exists("Postil Done") && d.exists("Close Claude") && d.exists("Book Full Screen") }
        await d.press("Postil Done")
        d.check(back, "leaving full screen brings all three back")
        d.check(d.exists("Suggestion: Check This"), "the attached postil stays attached until it's sent or taken off")
        await d.press("Remove Chat Postil", exact: false)
        await d.press("Claude Full Screen")
        await d.pause(1)
        await d.snap("claude-full")
        d.check(d.exists("Suggestion: Summarize"), "alone, Claude offers to go over the postils")
        await d.press("Exit Full Screen (Claude)")
        await d.press("Book Full Screen")
        await d.pause(1)
        await d.snap("book-full")
        d.check(d.exists("Exit Full Screen (Book)") && reader.currentPage == 3, "the book goes full screen on its page: \(reader.currentPage + 1)")
        await d.press("Exit Full Screen (Book)")
        await d.press("Close Claude")
        await d.press("Close Postils")
        let alone = await d.wait(5) { d.exists("Open Claude") && d.exists("Open Postils") }
        d.check(alone, "closing both leaves the book")
    }

    /// Asking about part of a page: circling or selecting attaches it to the next message
    /// to Claude, with its page, until it's sent or removed. Nothing is saved as a mark.
    private func pdfAsk() async {
        guard let reader = await openPDF("Linear Algebra") else { return }
        if d.exists("Close Claude") { await d.press("Close Claude") }
        let chat = reader.chat
        StandInClaude.answer = "It's perpendicular to both."
        let area = CGRect(x: 60, y: 60, width: 300, height: 130)
        func last() -> [JSONValue] { StandInClaude.bodies.last?["messages"]?.array?.last?["content"]?.array ?? [] }
        func kinds() -> [String] { last().compactMap { $0["type"]?.string } }
        func words() -> String { last().compactMap { $0["text"]?.string }.joined(separator: "\n") }
        func pictures() -> [String] { last().compactMap { $0["source"]?["data"]?.string } }
        func send(_ text: String) async {
            await d.type(text, into: "Ask Claude")
            _ = await d.wait(3) { d.isEnabled("Send to Claude") == true }
            await d.press("Send to Claude")
            _ = await d.wait(15) { !chat.isReplying }
        }

        await d.press("Circle Tool")
        d.check(reader.tool == .ask && !reader.pdfView.isInMarkupMode, "without a card, circling is for Claude; it doesn't write")
        d.check(d.exists("PDF Make Cards") && reader.tools.count == 4, "four tools leave Make Cards in the toolbar")
        reader.debugCircle(area, onPage: 3)
        let asks = await d.wait(5) { d.exists("Connect Claude") }
        d.check(asks && reader.composer == nil, "circling opens Claude, not a card; without a key it asks to connect")
        await d.type(StandInClaude.goodKey, into: "Claude API Key")
        await d.press("Connect Claude")
        let attached = await d.wait(5) { d.exists("Chat Part: page 2") }
        d.check(attached, "once connected, the circled part is there to ask about")
        d.check(reader.markCounts.asks == 1 && reader.lastRedrawnPages == [3], "and outlined, redrawing only its page")
        d.check(StandInClaude.bodies.isEmpty, "nothing is sent by itself")
        await d.pause(1)
        d.check(reader.currentPage == 3, "the page stays: \(reader.currentPage + 1)")
        await d.snap("attached")

        reader.go(toPage: 0)
        _ = await d.wait(5) { reader.currentPage == 0 }
        await send("What is this?")
        d.check(kinds() == ["image", "image", "text", "text"], "it goes with its page's picture and its own: \(kinds())")
        for piece in ["Page 2 (4 of 5)", "1.1 Products", "picture shows that part", "Take the cross", "What is this?"] {
            d.check(words().contains(piece), "even from another page, the message has: \(piece)")
        }
        d.check(chat.entries.first?.note == "About part of page 2", "the message says what it was about")
        await d.pause(0.5)
        let pictured = (try? await chat.page?.callJavaScript("return document.querySelectorAll('.me img').length")) as? Int
        d.check(pictured == 1, "and shows it")
        let cleared = await d.wait(3) { chat.part == nil && reader.markCounts.asks == 0 }
        d.check(cleared, "once sent, the outline goes")
        await d.pause(0.7)
        await d.snap("sent")

        reader.debugCircle(area, onPage: 3)
        await send("And again?")
        let plain = pictures().last
        d.check(kinds() == ["image", "text", "text"], "the page's picture isn't sent twice, the part's is")
        await d.press("Pen Tool")
        _ = await d.wait(5) { reader.debugVisibleCanvasPages.contains(3) }
        var ink = TestInk.drawing(["x=4"])
        ink.transform(using: CGAffineTransform(translationX: 120, y: 60))
        d.check(reader.debugDraw(ink, onPage: 3), "there's handwriting over it")
        await d.press("Circle Tool")
        reader.debugCircle(area, onPage: 3)
        await send("Without my writing")
        d.check(pictures() == [plain].compactMap(\.self), "the part's picture leaves it out")
        await d.press("Include Writing in Chat")
        reader.debugCircle(area, onPage: 3)
        await send("With my writing")
        d.check(pictures().count == 2 && pictures().last != plain && words().contains("reader's own"), "until it's included")

        reader.debugCircle(CGRect(x: 100, y: 200, width: 300, height: 200), onPage: 1)
        await send("What's in this scan?")
        d.check(words().contains("It has no text in the PDF"), "a part with no text can be asked about")

        reader.debugCircle(area, onPage: 3)
        _ = await d.wait(3) { d.exists("Remove Chat Part") }
        await d.press("Remove Chat Part")
        let removed = await d.wait(3) { reader.markCounts.asks == 0 && d.exists("Chat Page", exact: false) }
        d.check(removed, "Remove takes it off")

        StandInClaude.delay = 2
        reader.debugCircle(area, onPage: 3)
        await d.type("Never mind", into: "Ask Claude")
        await d.press("Send to Claude")
        _ = await d.wait(5) { chat.entries.last?.isStreaming == true }
        await d.press("Stop Reply")
        _ = await d.wait(5) { !chat.isReplying }
        d.check(chat.part?.pageIndex == 3 && chat.draft == "Never mind", "stopped before a word, the part comes back with the message")
        StandInClaude.delay = 0.01
        chat.part = nil

        await d.press("Select Tool")
        _ = reader.debugSelect(fromPage: 2, throughPage: 3)
        let offered = await d.wait(3) { d.exists("Highlight Selection") }
        d.check(offered && !d.exists("Ask About Selection"), "with Claude open, a selection needs no Ask button")
        await d.press("Close Claude")
        _ = await d.wait(3) { d.exists("Ask About Selection") }
        await d.press("Ask About Selection")
        d.check(chat.part?.pageIndex == 2 && chat.part?.text.contains("A vector has a length.") == true && chat.part?.text.contains("cross") == true,
                "a selection keeps all its text, from its first page: \(chat.part?.text ?? "-")")
        d.check(reader.selectedText == nil, "and is cleared")
        d.check(storedMarks.isEmpty && reader.marks.isEmpty, "nothing is kept as a mark")

        do {
            let above = try await reader.book.sections(atPage: 3, y: 20).map(\.title)
            let below = try await reader.book.sections(atPage: 3, y: 200).map(\.title)
            d.check(above == ["Chapter 1 Vectors"] && below == ["Chapter 1 Vectors", "1.1 Products"],
                    "above a heading is still the section before it: \(above), \(below)")
        } catch {
            d.check(false, "sections can be read: \(error)")
        }
    }

    /// Make Cards opens the composer. Circling text puts it on the front; the PDF keeps
    /// searching and scrolling underneath; circling on another page fills the back.
    private var problemSets: [ProblemSet] {
        (try? context.fetch(FetchDescriptor<ProblemSet>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    private func setDetailPane() async {
        await d.press("Study")
        await d.press("Calc 1")
        let pane = await d.wait(5) { d.exists("Edit Card") }
        d.check(pane, "a wide window shows the selected card beside the list")
        d.check(d.isSelected("Card: Theorem: for vectors $\\mathbf{P}$ and $\\mathbf{Q}$,") == true, "the first card is selected")
        await d.pause(3)
        await d.snap("pane")
        await d.press("Card: Differentiate $x^3$.")
        d.check(d.isSelected("Card: Differentiate $x^3$.") == true, "tapping a card selects it")
        await d.pause(2)
        await d.snap("selected")
        await d.press("Edit Card")
        let editor = await d.wait(5) { d.exists("Check My Written Answer") }
        d.check(editor && d.isSelected("Check My Written Answer") == false, "Edit opens it, not checking answers")
        await d.press("Check My Written Answer")
        await d.pause(2)
        d.check(d.isSelected("Check My Written Answer") == true, "turning it on takes the back as the answer")
        await d.snap("editor")
    }

    private func studyAllDue() async {
        await d.press("Study")
        await d.pause(1)
        d.check(d.isEnabled("Study All Due") == true, "Study All Due is there with cards due")
        await d.snap("home")
        await d.press("Study All Due")
        let started = await d.wait(5) { StudySession.latest?.title == "All Sets" && StudySession.latest?.card != nil }
        guard started, let session = StudySession.latest else { return d.check(false, "studying starts") }
        d.check(session.counts.new == 5, "each set keeps its own new-card limit: 3 + 2 = \(session.counts.new)")
        await d.pause(2)
        await d.snap("first-card")
        var shown: [String] = []
        while let card = session.card, shown.count < 6 {
            shown.append(card.set?.title ?? "?")
            session.reveal()
            session.rate(.easy)
            await d.pause(0.3)
        }
        let alternates = shown.count == 5 && zip(shown.prefix(4), shown.dropFirst().prefix(3)).allSatisfy { $0 != $1 }
            && shown.filter { $0 == "Calc 1" }.count == 3
        d.check(alternates, "the sets take turns until one runs out: \(shown)")
        let done = await d.wait(3) { session.phase == .finished }
        d.check(done, "and it ends when everything due is done")
        await d.snap("done")
    }

    private func cardsFolderSet() async {
        UserDefaults.standard.removeObject(forKey: AppSettings.Key.cardsLastSetID)
        guard let reader = await openPDF() else { return }
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { reader.composer != nil }
        guard let composer = reader.composer else { return d.check(false, "the composer opens") }
        d.check(d.exists("Composer Set: Calc 1"), "a PDF in Calc 1 adds to a Calc 1 set")
        await d.snap("folder-set")
        for n in 1...2 {
            reader.debugCircle(TestPDF.definitionRect.insetBy(dx: -8, dy: -8), onPage: 0)
            _ = await d.wait(3) { !composer.front.isEmpty && d.isEnabled("PDF Add Card") == true }
            await d.press("PDF Add Card")
            _ = await d.wait(5) { cards.count == n }
        }
        let sets = problemSets
        d.check(sets.count == 1 && sets.first?.title == "Calc 1" && sets.first?.folder?.name == "Calc 1"
                && sets.first?.problems.count == 2,
                "both cards go to one set, Calc 1, tied to the folder: \(sets.map { "\($0.title) \($0.problems.count)" })")
        d.check(UserDefaults.standard.string(forKey: AppSettings.Key.cardsLastSetID) == nil,
                "a folder's set isn't remembered for things outside the folder")
        await d.press("Done")

        let other = "Jane Doe - Real Analysis, 2nd Edition (2020)"
        guard let second = await openPDF(other) else { return }
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { second.composer != nil }
        guard let composer2 = second.composer else { return d.check(false, "the composer opens") }
        d.check(d.exists("Composer Set: Real Analysis"), "a PDF outside folders gets a short set name, not the file name")
        second.debugCircle(TestPDF.definitionRect.insetBy(dx: -8, dy: -8), onPage: 0)
        _ = await d.wait(3) { !composer2.front.isEmpty && d.isEnabled("PDF Add Card") == true }
        await d.press("PDF Add Card")
        _ = await d.wait(5) { cards.count == 3 }
        d.check(problemSets.map(\.title) == ["Calc 1", "Real Analysis"], "in a new set, Real Analysis: \(problemSets.map(\.title))")
        await d.press("Done")

        await showLibrary()
        await d.press("Rename Folder Calc 1")
        _ = await d.wait(3) { d.exists("Rename Folder") }
        await d.type("Calculus I", into: "Folder Name")
        await d.press("Confirm Folder Name")
        let renamed = await d.wait(3) { problemSets.first?.title == "Calculus I" }
        d.check(renamed, "renaming the folder renames its set: \(problemSets.map(\.title))")

        await d.press("Delete Folder Calculus I")
        await d.press("Confirm Delete Folder")
        let deleted = await d.wait(3) { folders.isEmpty }
        let kept = problemSets.first
        d.check(deleted && kept?.title == "Calculus I" && kept?.problems.count == 2 && kept?.folder == nil,
                "deleting the folder keeps its set and cards")
    }

    private var folders: [Folder] {
        (try? context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
    }

    private func note(_ title: String) -> Note? {
        (try? context.fetch(FetchDescriptor<Note>()))?.first { $0.title == title }
    }

    /// Opens the Notes list (it hides while a note is open).
    private func showLibrary() async {
        if d.exists("Notes") { await d.press("Notes") }
        await d.pause(1)
        await d.press("Show Library")
        _ = await d.wait(5) { d.exists("Vectors") }
    }

    /// With no folders the list is as before; New Folder makes one, Move puts notes and
    /// PDFs in it (and back out), and Move can make a folder on the way.
    private func foldersCreateMove() async {
        await showLibrary()
        d.check(d.exists("Vectors") && d.exists("Limits") && d.exists("Calculus"), "the list shows both notes and the PDF")
        d.check(!d.exists("Folder: No Folder"), "with no folders, there's no No Folder section")
        await d.snap("flat")
        await d.press("New Folder")
        let asked = await d.wait(3) { d.exists("For a course or topic, like Linear Algebra.") }
        d.check(asked, "New Folder asks for a name")
        d.check(d.isEnabled("Confirm Folder Name") == false, "Create waits for a name")
        await d.type("Linear Algebra", into: "Folder Name")
        await d.press("Confirm Folder Name")
        let made = await d.wait(3) { folders.map(\.name) == ["Linear Algebra"] }
        d.check(made, "the folder is made: \(folders.map(\.name))")
        let shown = await d.wait(3) { d.exists("Folder: Linear Algebra") && d.exists("Folder: No Folder") }
        d.check(shown, "the list shows the folder, then No Folder")
        d.check(d.exists("Hold a note and choose Move to Folder."), "the empty folder says how to fill it")
        await d.snap("empty folder")

        await d.press("Move Vectors")
        let dialog = await d.wait(3) { d.exists("Move To: Linear Algebra") && d.exists("Move To: New Folder") }
        d.check(dialog, "Move asks where to")
        d.check(d.isEnabled("Move To: No Folder") == false, "No Folder is ticked, not offered, for something already there")
        await d.snap("move sheet")
        await d.press("Move To: Linear Algebra")
        let moved = await d.wait(3) { note("Vectors")?.folder?.name == "Linear Algebra" }
        d.check(moved, "Vectors is in Linear Algebra")
        d.check(d.exists("Linear Algebra, 1 item"), "the folder counts 1 item")
        d.check(!d.exists("Hold a note and choose Move to Folder."), "and isn't empty any more")
        await d.press("Move Calculus")
        await d.press("Move To: Linear Algebra")
        let pdfMoved = await d.wait(3) { pdfItems.first?.folder?.name == "Linear Algebra" }
        d.check(pdfMoved, "a PDF moves the same way")
        d.check(d.exists("Linear Algebra, 2 items"), "the folder counts 2 items")
        await d.snap("filed")

        await d.press("Move Vectors")
        d.check(d.isEnabled("Move To: Linear Algebra") == false, "not offering the folder it's already in")
        await d.press("Move To: No Folder")
        let back = await d.wait(3) { note("Vectors")?.folder == nil }
        d.check(back, "Move to No Folder takes it out again")

        await d.press("Move Limits")
        await d.press("Move To: New Folder")
        let named = await d.wait(3) { d.isEnabled("Confirm New Folder") == false }
        d.check(named, "Move can make a new folder, waiting for its name")
        await d.type("Calculus I", into: "New Folder Name")
        await d.pause(0.5)
        await d.snap("new folder from move")
        await d.press("Confirm New Folder")
        let intoNew = await d.wait(3) { note("Limits")?.folder?.name == "Calculus I" }
        d.check(intoNew, "and Limits goes into it")
        d.check(folders.map(\.name) == ["Linear Algebra", "Calculus I"], "new folders go at the end: \(folders.map(\.name))")
        await d.pause(0.5)
        await d.snap("two folders")
    }

    /// Reorder, collapse, rename, New Note Here, and deleting a folder keeps its notes.
    private func foldersManage() async {
        await showLibrary()
        d.check(folders.map(\.name) == ["Algebra", "Calculus"], "starts with Algebra, then Calculus")
        await d.snap("folders")
        await d.press("Move Folder Calculus Up")
        let reordered = await d.wait(3) { folders.map(\.name) == ["Calculus", "Algebra"] }
        d.check(reordered, "Move Up puts Calculus first: \(folders.map(\.name))")
        d.check(d.isEnabled("Move Folder Calculus Up") == false, "and the first folder can't move up")

        await d.press("Folder: Calculus")
        let hidden = await d.wait(3) { !d.exists("Limits") }
        d.check(hidden, "collapsing Calculus hides what's in it")
        d.check(d.exists("Vectors"), "but not other folders")
        await d.snap("collapsed")
        await d.press("Folder: Calculus")
        let open = await d.wait(3) { d.exists("Limits") }
        d.check(open, "and expanding shows it again")

        await d.press("Rename Folder Algebra")
        let renaming = await d.wait(3) { d.exists("Rename Folder") }
        d.check(renaming && d.textField("Folder Name") == "Algebra", "Rename starts from the current name")
        await d.type("Linear Algebra", into: "Folder Name")
        await d.press("Confirm Folder Name")
        let renamed = await d.wait(3) { folders.map(\.name) == ["Calculus", "Linear Algebra"] }
        d.check(renamed, "the folder is renamed: \(folders.map(\.name))")

        await d.press("New Note in Linear Algebra")
        let created = await d.wait(3) {
            ((try? context.fetch(FetchDescriptor<Note>())) ?? []).contains { $0.title.isEmpty && $0.folder?.name == "Linear Algebra" }
        }
        d.check(created, "New Note Here makes the note in that folder")
        await showLibrary()

        await d.press("Delete Folder Calculus")
        let message = "The 1 note and 1 PDF in it move to No Folder. Nothing is deleted but the folder."
        let asking = await d.wait(3) { d.exists(message) }
        d.check(asking, "deleting asks first, and says the notes stay")
        await d.snap("delete")
        await d.press("Confirm Delete Folder")
        let deleted = await d.wait(3) { folders.map(\.name) == ["Linear Algebra"] }
        d.check(deleted, "the folder is gone: \(folders.map(\.name))")
        d.check(note("Limits") != nil && note("Limits")?.folder == nil, "Limits is kept, in No Folder")
        d.check(pdfItems.count == 1 && pdfItems.first?.folder == nil, "the PDF is kept, in No Folder")
        await d.pause(0.5)
        await d.snap("after delete")
    }

    private func pdfTouch() async {
        guard let reader = await openPDF() else { return }
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { reader.composer != nil }
        var last = ""
        for _ in 0..<1800 {
            let c = reader.composer
            let state = "tool=\(reader.tool) side=\(c.map { "\($0.side)" } ?? "-") front=\(c?.front.prefix(40) ?? "") | back=\(c?.back.prefix(40) ?? "") | marks=\(reader.markCounts.draft)"
            if state != last { print("TOUCH STATE " + state); last = state }
            await d.pause(0.1)
        }
        d.check(true, "touch session over")
    }

    private func pdfCardCircle() async {
        guard let reader = await openPDF() else { return }
        await d.press("PDF Make Cards")
        let opened = await d.wait(5) { reader.composer != nil && d.exists("Close Composer") }
        d.check(opened, "Make Cards opens the composer")
        d.check(reader.tool == .circle, "with the Circle tool")
        d.check(reader.tool == .circle && reader.tools.count == 4, "circling is for the card now")
        guard let composer = reader.composer else { return }
        d.check(composer.side == .front, "starting on the front")
        d.check(d.canvases.isEmpty, "the strip has no writing page until asked for")
        await d.press("Composer Write")
        await d.pause(0.5)
        let pageFrame = { d.canvas.map { $0.convert($0.bounds, to: nil) } }
        let before = pageFrame()
        reader.debugCircle(TestPDF.definitionRect.insetBy(dx: -8, dy: -8), onPage: 0)
        let took = await d.wait(3) { composer.front == TestPDF.definition }
        d.check(took, "circling puts the printed text on the front: \(composer.front)")
        await d.pause(0.5)
        d.check(before != nil && pageFrame() == before,
                "the writing page doesn't move when text is taken: \(String(describing: before)) → \(String(describing: pageFrame()))")
        d.check(reader.markCounts.draft == 1, "and marks where it came from")
        await d.snap("front")
        await d.press("Composer Back")
        d.check(composer.side == .back, "tapping the Back side fills the back")

        await d.type("Derivative", into: "Search PDF")
        await d.press("Run Search")
        let found = await d.wait(5) { d.exists("Result 1 of 1") && reader.searchResultPage == 2 }
        d.check(found, "search still works with the composer open (result on page \((reader.searchResultPage ?? -1) + 1))")
        d.check(reader.composer === composer && composer.front == TestPDF.definition, "and the card is kept")
        reader.debugCircle(TestPDF.searchRect.insetBy(dx: -6, dy: -6), onPage: 2)
        let back = await d.wait(3) { composer.back.hasPrefix("Derivative of a sum") }
        d.check(back, "circling on another page fills the back: \(composer.back)")
        await d.snap("back")

        d.check(d.isEnabled("PDF Add Card") == true, "a card with both sides can be added")
        await d.press("PDF Add Card")
        let added = await d.wait(5) { cards.count == 1 }
        d.check(added, "Add Card makes the card")
        guard let card = cards.first else { return }
        d.check(card.front == TestPDF.definition && card.back.hasPrefix("Derivative of a sum"), "with both sides as taken")
        d.check(card.answers.isEmpty, "prose on the back isn't checked")
        d.check(card.pdfSource?.pageIndex == 0 && card.pdfSource?.pdfID == reader.item.id, "and remembers where it came from")
        d.check(card.set?.title == "Calculus" || card.set != nil, "into a set (\(card.set?.title ?? "-"))")
        d.check(composer.front.isEmpty && composer.back.isEmpty && composer.side == .front, "the composer starts the next card")
        d.check(d.exists("Composer: Added to", exact: false), "and says where the card went")
        let unmarked = await d.wait(3) { reader.markCounts == (0, 0, 0) }
        d.check(unmarked, "no marks stay on the page once the card is added: \(reader.markCounts)")
        await d.snap("added")
    }

    /// Typed front, handwritten math on the back, Check Answer on: the math is the
    /// answer study checks.
    /// A side can be skipped.
    private func pdfCardWriteMath() async {
        guard let reader = await openPDF() else { return }
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { reader.composer != nil }
        guard let composer = reader.composer else { return }
        d.check(d.isEnabled("PDF Add Card") == false, "Add Card waits for something on the card")
        d.check(d.canvases.isEmpty, "no writing page until Write by Hand")
        await d.type("Differentiate $x^3$.", into: "Composer Text")
        d.check(composer.front == "Differentiate $x^3$.", "typing fills the front")
        await d.press("Composer Back")
        d.check(composer.side == .back, "on the back")
        await d.press("Composer Write")
        await d.press("Grow Composer")
        await d.snap("grown")
        // Write "3x^2" on the back's page, as handwriting.
        d.check(d.canvases.count == 1, "the composer's page is on screen")
        let pageFrame = { d.canvas.map { $0.convert($0.bounds, to: nil) } }
        let before = pageFrame()
        d.canvas?.debugReplaceDrawing(TestInk.drawing(["3x^2"], top: 80))
        let read = await d.wait(30) { !composer.isReading && !composer.writtenText(.back).isEmpty }
        d.check(read, "the page reads the handwriting")
        d.check(composer.cardText(.back).hasPrefix("$$") && composer.cardText(.back).contains("3x"),
                "the back is the math: \(composer.cardText(.back))")
        d.check(d.exists("Back face"), "shown on the Back side")
        await d.pause(0.5)
        d.check(before != nil && pageFrame() == before,
                "the page doesn't move when the writing is read: \(String(describing: before)) → \(String(describing: pageFrame()))")
        _ = await d.wait(3) { d.isEnabled("PDF Add Card") == true }
        await d.pause(1.5)
        await d.snap("math")
        await d.press("Check Answer")
        await d.press("PDF Add Card")
        _ = await d.wait(5) { cards.count == 1 }
        guard let card = cards.first else {
            d.check(false, "no card was made")
            return
        }
        let answer = card.answers.first?.latex ?? ""
        d.check(card.answers.count == 1 && answer.contains("3x"), "with Check Answer on, the written math is the answer: \(answer)")
        d.check(card.pdfSource == nil, "nothing was taken from the page, so no source")

        // Skip the front: only a back.
        d.check(composer.side == .front, "back on the front for the next card")
        await d.press("Composer Back")
        reader.debugCircle(TestPDF.definitionRect.insetBy(dx: -8, dy: -8), onPage: 0)
        _ = await d.wait(3) { !composer.back.isEmpty && d.isEnabled("PDF Add Card") == true }
        await d.press("PDF Add Card")
        let second = await d.wait(5) { cards.count == 2 }
        d.check(second && cards.last?.front.isEmpty == true && cards.last?.back == TestPDF.definition,
                "a skipped front leaves it to fill in later")

        let session = StudySession(set: card.set!, context: context)
        session.page.drawing = TestInk.drawing(["3x^2"])
        _ = await d.wait(10) { !session.page.lines.isEmpty }
        session.reveal()
        _ = await d.wait(30) {
            if case .correct = session.check { true } else if case .incorrect = session.check { true } else { false }
        }
        if case .correct = session.check {
            d.check(true, "study marks a matching written answer correct")
        } else {
            d.check(false, "study check: \(String(describing: session.check))")
        }
    }

    /// Writing, switching sides, Clear, and Add Card leave no ink, line boxes, or PDF marks
    /// behind on a side that was cleared.
    private func pdfCardClear() async {
        guard let reader = await openPDF() else { return }
        await d.press("PDF Make Cards")
        _ = await d.wait(5) { reader.composer != nil }
        guard let composer = reader.composer else { return }
        await d.press("Composer Write")
        await d.press("Grow Composer")
        let boxes = { d.canvas.map { canvas in (canvas.drawing.strokes.count, d.boxColors(of: canvas)) } }

        reader.debugCircle(TestPDF.definitionRect.insetBy(dx: -8, dy: -8), onPage: 0)
        d.canvas?.debugReplaceDrawing(TestInk.drawing(["2x=8"], top: 80))
        _ = await d.wait(30) { !composer.isReading && !composer.writtenText(.front).isEmpty }
        await d.pause(1)
        await d.snap("front-written")
        d.check(boxes()?.1.isEmpty == false, "the front's writing has boxes: \(String(describing: boxes()))")
        d.check(reader.markCounts.draft == 1, "the circle is marked on the PDF")

        await d.press("Composer Back")
        await d.pause(1)
        await d.snap("back-blank")
        d.check(boxes().map { $0.0 == 0 && $0.1.isEmpty } == true, "the back starts blank: \(String(describing: boxes()))")

        await d.press("Composer Front")
        await d.pause(1)
        d.check(boxes()?.0 ?? 0 > 0, "the front's writing is still there going back")
        await d.press("Clear Side")
        await d.pause(1.5)
        await d.snap("front-cleared")
        d.check(boxes().map { $0.0 == 0 && $0.1.isEmpty } == true, "Clear leaves no ink or boxes: \(String(describing: boxes()))")
        d.check(composer.cardText(.front).isEmpty, "the front is empty: \(composer.cardText(.front))")
        d.check(reader.markCounts.draft == 0, "Clear takes the circle's mark off the PDF: \(reader.markCounts)")

        // Write again after Clear: the new page reads, and old boxes don't come back.
        d.canvas?.debugReplaceDrawing(TestInk.drawing(["x=4"], top: 80))
        _ = await d.wait(30) { !composer.isReading && !composer.writtenText(.front).isEmpty }
        await d.pause(1)
        d.check(boxes()?.1.count == 1, "only the new writing has a box: \(String(describing: boxes()))")
        await d.press("Composer Back")
        d.canvas?.debugReplaceDrawing(TestInk.drawing(["3x^2"], top: 80))
        _ = await d.wait(30) { !composer.isReading && !composer.writtenText(.back).isEmpty }
        _ = await d.wait(3) { d.isEnabled("PDF Add Card") == true }
        await d.press("PDF Add Card")
        _ = await d.wait(5) { cards.count == 1 }
        await d.pause(1.5)
        await d.snap("after-add")
        d.check(composer.side == .front && boxes().map { $0.0 == 0 && $0.1.isEmpty } == true,
                "the next card starts on a blank front: \(String(describing: boxes()))")
        await d.press("Composer Back")
        await d.pause(1)
        d.check(boxes().map { $0.0 == 0 && $0.1.isEmpty } == true, "and a blank back: \(String(describing: boxes()))")
    }

    /// Selected text goes on the card too; circling where there's no text says so;
    /// Write by Hand opens and hides; the composer closes.
    private func pdfCardSelection() async {
        guard let reader = await openPDF() else { return }
        d.check(reader.composer == nil, "no composer at first")
        let selected = reader.debugSelect(TestPDF.searchWord)
        d.check(selected, "text is selected")
        let offered = await d.wait(3) { d.exists("Add Selection to Card") }
        d.check(offered, "a selection can go on a card")
        await d.press("Add Selection to Card")
        let opened = await d.wait(5) { reader.composer?.front == TestPDF.searchWord }
        d.check(opened, "it starts a card with the selection on the front: \(reader.composer?.front ?? "-")")
        guard let composer = reader.composer else { return }
        d.check(reader.markCounts.draft == 1, "marked as taken")
        await d.press("Edit Front Text")
        let editing = await d.wait(3) { d.exists("Done Editing") }
        d.check(editing, "Edit shows the front's text to type or fix")
        await d.pause(0.5)
        await d.snap("edit")
        await d.press("Done Editing")
        let edited = await d.wait(3) { !d.exists("Done Editing") }
        d.check(edited, "and Done puts it away")

        await d.press("Composer Back")
        d.check(composer.side == .back, "the Back side can be picked directly")
        reader.startCard()
        reader.debugCircle(CGRect(x: 300, y: 600, width: 200, height: 80), onPage: 2)
        let told = await d.wait(3) { d.exists("Composer: No text there", exact: false) }
        d.check(told, "circling where there's no text says so")
        d.check(composer.back.isEmpty, "and adds nothing")

        d.check(d.canvases.isEmpty, "the strip alone covers little of the page")
        await d.snap("collapsed")
        await d.press("Composer Write")
        let writing = await d.wait(3) { d.canvases.count == 1 }
        d.check(writing, "Write by Hand opens a page to write on")
        await d.press("Composer Write")
        let hidden = await d.wait(3) { d.canvases.isEmpty }
        d.check(hidden, "and pressing it again hides it")
        await d.press("Close Composer")
        let closed = await d.wait(3) { reader.composer == nil }
        d.check(closed, "Close ends the card")
        d.check(reader.markCounts.draft == 0, "and clears its marks")
        d.check(cards.isEmpty, "without adding it")
        d.check(reader.tool == .select, "back to Select")
    }

    /// Study's Show in PDF shows the card's page over study, then study carries on.
    private func pdfCardShowInPDF() async {
        let shown = await d.wait(8) { d.exists("Show Answer") }
        d.check(shown, "studying shows the card")
        d.check(!d.exists("Show in PDF"), "the source isn't offered before revealing")
        await d.press("Show Answer")
        let offered = await d.wait(5) { d.exists("Show in PDF") }
        d.check(offered, "revealing offers Show in PDF")
        await d.press("Show in PDF")
        let opened = await d.wait(8) { d.exists("Source: Calculus, page 3") }
        d.check(opened, "it shows the card's page of the PDF")
        await d.pause(1)
        await d.snap("source")
        await d.press("Close Source")
        let back = await d.wait(5) { !d.exists("Source: Calculus", exact: false) && d.exists("Rate Good") }
        d.check(back, "closing returns to the card, still revealed")
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}


/// A math server for scenarios: answers with fixed LaTeX (or fails) and keeps the pictures.
@MainActor
final class StandInMathServer: PrintedMathReading, @unchecked Sendable {
    var latex: String
    var delay: TimeInterval = 0
    var failure: PrintedMathError?
    private(set) var pictures: [Data] = []

    init(latex: String) { self.latex = latex }

    nonisolated func latex(fromPNG png: Data) async throws -> String {
        try await answer(png)
    }

    private func answer(_ png: Data) async throws -> String {
        pictures.append(png)
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        if let failure { throw failure }
        return latex
    }
}
#endif
