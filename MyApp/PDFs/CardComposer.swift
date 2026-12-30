import CoreGraphics
import Foundation
import MathDBCore
import Observation
import OSLog
import SwiftData

/// Builds cards from a PDF, one at a time, in two steps: the front, then the back.
///
/// Each side has text taken from the PDF (circled or selected, see
/// `PDFReaderController`) or typed, and a small note page to write on, read the same way
/// as a note (text and math, line by line). A side's card text is the taken text, then
/// the page's reading. A side may be skipped and filled in later. The PDF stays usable underneath the whole time.
/// A card remembers where in the PDF it came from (`Problem.pdfSource`) instead of
/// keeping a picture of it.
@MainActor
@Observable
final class CardComposer {
    enum Side: String, CaseIterable, Identifiable {
        case front
        case back

        var id: Self { self }
        var title: String { self == .front ? "Front" : "Back" }
    }

    let pdf: PDFItem
    /// The side page text and writing go to.
    var side: Side = .front
    /// Text taken from the PDF or typed, per side.
    var front = ""
    var back = ""
    /// The note page written on, per side.
    let frontPage = NoteEditorModel(note: Note())
    let backPage = NoteEditorModel(note: Note())
    /// Whether the card checks a written answer against its back (see `CardStrip`).
    /// Off unless asked for: a theorem or definition has no single answer to write.
    var checksAnswer = false

    /// The back as an answer to check, if it's one expression.
    var checkableAnswer: String? { CardText.answer(in: cardText(.back)) }

    /// The set cards go to; `nil` makes a new one (see `CardDestination`).
    var setID: UUID? {
        didSet { CardDestination.remember(setID, folder: pdf.folder) }
    }
    /// What a new set would be called.
    var newSetTitle: String { CardDestination.newSetTitle(itemTitle: pdf.displayTitle, folder: pdf.folder) }
    /// Shown under the editor: what just happened, or what went wrong.
    private(set) var message: String?
    private(set) var addedCount = 0
    /// Where each side's taken text came from, in the order it was taken.
    private(set) var frontSources: [PDFSource] = []
    private(set) var backSources: [PDFSource] = []
    /// Where the text on this card came from: the front's, then the back's.
    var sources: [PDFSource] { frontSources + backSources }
    /// How a circle is read: its printed text, or a picture of it read as LaTeX by the
    /// math server. Auto reads math when the text looks like math (`CardText.looksLikeMath`).
    var circleMode: InkMode {
        didSet { UserDefaults.standard.set(circleMode.rawValue, forKey: AppSettings.Key.cardsCircleMode) }
    }
    /// The math server; nil when the app has none, and circles are then read as text.
    let mathReader: (any PrintedMathReading)?
    /// Pictures being read by the math server.
    private(set) var mathReads = 0
    private var mathTasks: [UUID: (side: Side, task: Task<Void, Never>)] = [:]

    init(pdf: PDFItem, mathReader: (any PrintedMathReading)? = MathServerClient.configured) {
        self.pdf = pdf
        self.mathReader = mathReader
        circleMode = UserDefaults.standard.string(forKey: AppSettings.Key.cardsCircleMode)
            .flatMap(InkMode.init(rawValue:)) ?? .auto
        setID = CardDestination.startingSetID(folder: pdf.folder)
    }

    /// The taken or typed text of the side being built.
    var text: String {
        get { side == .front ? front : back }
        set { if side == .front { front = newValue } else { back = newValue } }
    }

    func page(for side: Side) -> NoteEditorModel { side == .front ? frontPage : backPage }
    /// The page of the side being built.
    var page: NoteEditorModel { page(for: side) }

    /// What the side's page reads as, as card text.
    func writtenText(_ side: Side) -> String {
        let page = page(for: side)
        return CardDraft.text(of: Set(page.lines.indices), lines: page.lines, page: page.page)
    }

    /// The side as it goes on the card: taken text, then what's written.
    func cardText(_ side: Side) -> String {
        CardText.appending(writtenText(side), to: side == .front ? front : back)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isEmpty: Bool { cardText(.front).isEmpty && cardText(.back).isEmpty }
    /// While a page still has lines to read, its text isn't final.
    var isReading: Bool {
        mathReads > 0
            || [frontPage, backPage].contains { page in page.isRecognizing || page.lines.contains(where: \.isPending) }
    }
    /// A card needs something on at least one side; the other can be filled in later.
    var canAdd: Bool { !isEmpty && !isReading }

    /// Starts reading the pages. Call when the composer appears.
    func start() async {
        await frontPage.start()
        await backPage.start()
    }

    /// Stops reading. Call when the composer closes.
    func close() {
        frontPage.close()
        backPage.close()
        cancelMathReads()
    }

    // MARK: - Collecting

    /// Adds text taken from a page to the current side.
    func take(_ pageText: String, from source: PDFSource) {
        guard !pageText.isEmpty else {
            message = "No text there. Type it, or write it on the page."
            return
        }
        text = CardText.appending(pageText, to: text)
        addSource(source, to: side)
        message = nil
    }

    /// Whether a circle with this printed text should be read as math.
    func readsAsMath(_ pageText: String) -> Bool {
        switch circleMode {
        case .text: false
        case .math: true
        case .auto: CardText.looksLikeMath(pageText)
        }
    }

    /// Adds a circle to the current side: as math read from its picture when it should
    /// be (and there's a server), else as its printed text. If the server can't read it,
    /// the printed text goes on instead and the message says why.
    func take(circle pageText: String, picture: @escaping () -> Data?, from source: PDFSource) {
        let traceID = DebugTrace.event("circle", [
            "side": side.rawValue, "mode": circleMode.rawValue, "printed": pageText,
            "asMath": readsAsMath(pageText), "server": mathReader != nil, "page": source.pageIndex,
            "rect": [source.rect.minX, source.rect.minY, source.rect.width, source.rect.height].map { Double($0) },
        ])
        if DebugTrace.isEnabled, let png = picture() { DebugTrace.save(png, named: "\(traceID).png") }
        guard readsAsMath(pageText) else { return take(pageText, from: source) }
        guard let mathReader else {
            take(pageText, from: source)
            if circleMode == .math { message = "Reading math needs the math server, which isn't set up." }
            return
        }
        guard let png = picture() else { return take(pageText, from: source) }
        let side = side, id = UUID()
        addSource(source, to: side)
        mathReads += 1
        message = nil
        let task = Task { [weak self] in
            let result: Result<String, any Error>
            let started = ContinuousClock.now
            do { result = .success(try await mathReader.latex(fromPNG: png)) } catch { result = .failure(error) }
            let elapsed = ContinuousClock.now - started
            DebugTrace.event("math-result", [
                "circle": traceID, "cancelled": Task.isCancelled,
                "ms": Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000),
                "latex": (try? result.get()) ?? NSNull(),
                "error": { if case .failure(let error) = result { "\(error)" } else { nil } }() ?? NSNull(),
            ])
            guard let self, !Task.isCancelled else { return }
            self.mathReads -= 1
            self.mathTasks[id] = nil
            self.finishMath(result, printed: pageText, side: side)
        }
        mathTasks[id] = (side, task)
    }

    private func addSource(_ source: PDFSource, to side: Side) {
        if side == .front { frontSources.append(source) } else { backSources.append(source) }
    }

    private func finishMath(_ result: Result<String, any Error>, printed: String, side: Side) {
        let addition: String
        switch result {
        case .success(let latex) where !latex.isEmpty && KaTeXCheck.error(latex) != nil:
            // The server checks this too; a card must never show a KaTeX error.
            addition = printed
            message = printed.isEmpty ? "The math there couldn't be read cleanly. Type it, or write it on the page."
                                      : "The math there couldn't be read cleanly. Took the printed text instead."
            Log.recognition.error("Unrenderable LaTeX from the math server: \(KaTeXCheck.error(latex) ?? "")")
        case .success(let latex) where !latex.isEmpty:
            addition = CardText.displayMath(latex)
        case .success:
            addition = printed
            message = "No math found there."
        case .failure(let error):
            addition = printed
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            message = printed.isEmpty ? "\(reason) Type it, or write it on the page."
                                      : "\(reason) Took the printed text instead."
            Log.recognition.error("Couldn't read printed math: \(error)")
        }
        if side == .front { front = CardText.appending(addition, to: front) }
        else { back = CardText.appending(addition, to: back) }
    }

    /// Stops reading circles of `side`, or of both sides.
    private func cancelMathReads(of side: Side? = nil) {
        for (id, read) in mathTasks where side == nil || read.side == side {
            read.task.cancel()
            mathTasks[id] = nil
        }
        mathReads = mathTasks.count
    }

    /// Whether the side has circles or writing still being read.
    func isReading(_ side: Side) -> Bool {
        mathTasks.values.contains { $0.side == side }
            || page(for: side).isRecognizing || page(for: side).lines.contains(where: \.isPending)
    }

    /// Clears the side being built.
    func clearSide() { clear(side) }

    /// Clears a side: its taken text, where that came from, circles still being read,
    /// and its page.
    func clear(_ side: Side) {
        DebugTrace.event("clear", ["side": side.rawValue, "taken": side == .front ? front : back,
                                   "written": writtenText(side)])
        cancelMathReads(of: side)
        if side == .front {
            front = ""
            frontSources = []
        } else {
            back = ""
            backSources = []
        }
        page(for: side).clear()
        message = nil
    }

    // MARK: - Adding

    /// Makes the card, adds it to the chosen set (or a new one), and starts the next card.
    @discardableResult
    func addCard(sets: [ProblemSet], context: ModelContext) throws -> Problem {
        let set = CardDestination.set(setID, among: sets, itemTitle: pdf.displayTitle, folder: pdf.folder,
                                      context: context)
        if setID != set.id { setID = set.id }
        let back = cardText(.back)
        let answers = checksAnswer ? CardText.answer(in: back).map { [AcceptedAnswer(latex: $0)] } ?? [] : []
        let card = Problem(front: cardText(.front), back: back, answers: answers,
                           sortIndex: (set.problems.map(\.sortIndex).max() ?? -1) + 1)
        card.pdfSource = sources.first
        DebugTrace.event("add-card", [
            "front": card.front, "back": card.back, "answers": answers.map(\.latex),
            "frontTaken": front, "backTaken": self.back,
            "frontWritten": writtenText(.front), "backWritten": writtenText(.back),
            "frontLines": frontPage.lines.map { $0.readingText ?? "(unread)" },
            "backLines": backPage.lines.map { $0.readingText ?? "(unread)" },
        ])
        card.set = set
        context.insert(card)
        set.updatedAt = .now
        try context.save()

        addedCount += 1
        message = "Added to \(set.title)."
        reset()
        Log.persistence.info("Added a card from a PDF to \(set.title, privacy: .private)")
        return card
    }

    func report(_ error: any Error) {
        message = "Couldn't add the card: \(error.localizedDescription)"
        Log.persistence.error("Couldn't add a card from a PDF: \(error)")
    }

    /// Starts over on an empty front.
    func reset() {
        front = ""
        back = ""
        frontPage.clear()
        backPage.clear()
        frontSources = []
        backSources = []
        cancelMathReads()
        side = .front
    }

}
