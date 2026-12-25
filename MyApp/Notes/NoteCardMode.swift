import Foundation
import MathDBCore
import Observation
import OSLog
import PencilKit
import SwiftData
import SwiftUI

/// Card mode on a note page: pick a card's front, then its back, and add the card to a
/// set. Two tools pick ink:
///
/// - **Lines**: tap the boxes the page found. Quick, but only whole lines, and only as
///   well as the lines were found (see docs/NOTES_TO_CARDS.md, "Limitation").
/// - **Box**: drag a box over any handwriting: part of a line, several lines, a column.
///
/// A face is a set of strokes from either tool. Its text comes from reading just those
/// strokes (`NoteEditorModel.lines(of:)`); the handwriting is kept too unless turned
/// off, so a misread line is never lost. Picks are kept as strokes, not line numbers,
/// so they stay put while the page is renumbered as you keep writing.
@MainActor
@Observable
final class NoteCardMaker {
    enum Tool: String, CaseIterable, Identifiable {
        case lines, box
        var id: Self { self }
        var title: String { self == .lines ? "Lines" : "Box" }
        var systemImage: String { self == .lines ? "text.alignleft" : "rectangle.dashed" }
        var hint: String {
            switch self {
            case .lines: "Lines are found automatically. Leave space between lines, or use Box."
            case .box: "Drag a box over any handwriting. Tap a box to remove it."
            }
        }
    }

    /// A box drawn over the page and the strokes it took.
    struct Box: Identifiable, Equatable {
        let id = UUID()
        var rect: CGRect
        var face: CardDraft.Face
        var strokes: Set<StrokeID>
    }

    /// How taps and drags pick ink.
    var tool: Tool = .lines
    /// The face that picked lines and boxes go to.
    var target: CardDraft.Face = .front
    /// Keep the selected handwriting on the card's faces as well as the text.
    var keepsHandwriting = true
    /// The set cards are added to; `nil` makes a new set named after the note.
    var setID: UUID? {
        didSet { UserDefaults.standard.set(setID?.uuidString, forKey: Self.lastSetKey) }
    }
    private(set) var addedCount = 0
    private(set) var lastAddedTo: String?
    /// Line keys of this note's lines that are already on a card.
    private(set) var usedLineKeys: Set<UInt64> = []

    /// Strokes of lines picked with the Lines tool.
    private var front: Set<StrokeID> = []
    private var back: Set<StrokeID> = []
    private(set) var boxes: [Box] = []
    /// Set when a box took no ink, to say so.
    private(set) var emptyBoxDrawn = false

    private static let lastSetKey = "cards.lastSetID"

    init() {
        setID = UserDefaults.standard.string(forKey: Self.lastSetKey).flatMap(UUID.init(uuidString:))
    }

    // MARK: - Selection

    /// The selection as a draft over the page's current lines.
    func draft(on page: NoteEditorModel) -> CardDraft {
        let strokes = page.drawing.strokes
        func lines(in ids: Set<StrokeID>) -> Set<Int> {
            Set(page.lines.indices.filter { index in
                page.lines[index].strokeIndices.contains { strokes.indices.contains($0) && ids.contains(StrokeID(strokes[$0])) }
            })
        }
        return CardDraft(front: lines(in: front), back: lines(in: back), target: target)
    }

    /// Adds the line to the target face, or takes it off whichever face it's on.
    func toggle(_ line: NoteLine, on page: NoteEditorModel) {
        let strokes = page.drawing.strokes
        let ids = Set(line.strokeIndices.filter(strokes.indices.contains).map { StrokeID(strokes[$0]) })
        guard !ids.isEmpty else { return }
        if !ids.isDisjoint(with: front) || !ids.isDisjoint(with: back) {
            front.subtract(ids)
            back.subtract(ids)
        } else if target == .front {
            front.formUnion(ids)
        } else {
            back.formUnion(ids)
        }
        syncReading(on: page)
    }

    func switchTarget() {
        target = target == .front ? .back : .front
    }

    func clearSelection() {
        front = []
        back = []
        boxes = []
        target = .front
    }

    // MARK: - Boxes

    /// A stroke belongs to a box when at least half of its bounds lie inside.
    static func strokes(in rect: CGRect, of drawing: PKDrawing) -> Set<StrokeID> {
        Set(drawing.strokes.filter { stroke in
            let bounds = stroke.renderBounds.insetBy(dx: -0.5, dy: -0.5)
            let inside = bounds.intersection(rect)
            guard !inside.isNull else { return false }
            return inside.width * inside.height >= 0.5 * bounds.width * bounds.height
        }.map(StrokeID.init))
    }

    /// Adds a box on the target face for the ink inside `rect` (page coordinates).
    func addBox(_ rect: CGRect, on page: NoteEditorModel) {
        let strokes = Self.strokes(in: rect, of: page.drawing)
        emptyBoxDrawn = strokes.isEmpty
        guard !strokes.isEmpty else { return }
        boxes.append(Box(rect: rect, face: target, strokes: strokes))
        syncReading(on: page)
    }

    func removeBox(_ id: Box.ID, on page: NoteEditorModel) {
        boxes.removeAll { $0.id == id }
        emptyBoxDrawn = false
        syncReading(on: page)
    }

    /// The boxes whose ink is still on the page (erasing all of a box's ink drops it).
    func liveBoxes(on page: NoteEditorModel) -> [Box] {
        let ids = Set(page.drawing.strokes.map(StrokeID.init))
        return boxes.filter { !$0.strokes.isDisjoint(with: ids) }
    }

    func regions(on page: NoteEditorModel) -> [PageRegion] {
        liveBoxes(on: page).map { box in
            PageRegion(id: box.id, rect: box.rect,
                       tint: box.face == .front ? Self.frontColor : Self.backColor,
                       title: box.face == .front ? "Front" : "Back")
        }
    }

    // MARK: - Reading faces

    /// Every stroke on the face, from picked lines and boxes, that's still on the page.
    func strokes(of face: CardDraft.Face, on page: NoteEditorModel) -> Set<StrokeID> {
        let live = Set(page.drawing.strokes.map(StrokeID.init))
        var ids = face == .front ? front : back
        for box in boxes where box.face == face { ids.formUnion(box.strokes) }
        return ids.intersection(live)
    }

    /// Whether the face's ink is exactly some of the page's lines, so their readings
    /// and reading order are used as they are.
    private func isWholeLines(_ face: CardDraft.Face, on page: NoteEditorModel) -> Bool {
        let picked = draft(on: page).selection(of: face)
        let strokes = page.drawing.strokes
        let lineIDs = Set(picked.flatMap { page.lines[$0].strokeIndices }.filter(strokes.indices.contains)
            .map { StrokeID(strokes[$0]) })
        return lineIDs == self.strokes(of: face, on: page)
    }

    /// The face's lines with their readings: the picked page lines, or, when boxes add
    /// ink that isn't whole lines, the face's own ink laid out and read on its own.
    func lines(of face: CardDraft.Face, on page: NoteEditorModel) -> [NoteLine] {
        if isWholeLines(face, on: page) {
            let picked = draft(on: page).selection(of: face)
            return page.lines.indices.filter(picked.contains).map { page.lines[$0] }
        }
        return page.lines(of: strokes(of: face, on: page))
    }

    func isEmpty(_ face: CardDraft.Face, on page: NoteEditorModel) -> Bool {
        strokes(of: face, on: page).isEmpty
    }

    func canAdd(on page: NoteEditorModel) -> Bool {
        !isEmpty(.front, on: page) && !isPending(on: page)
    }

    /// Whether any of the card's ink is still being read.
    func isPending(on page: NoteEditorModel) -> Bool {
        [CardDraft.Face.front, .back].contains { lines(of: $0, on: page).contains(where: \.isPending) }
    }

    /// Tells the page which ink to read beyond its own lines: faces that aren't whole lines.
    func syncReading(on page: NoteEditorModel) {
        page.readingRegions = [CardDraft.Face.front, .back]
            .filter { !isWholeLines($0, on: page) }
            .map { strokes(of: $0, on: page) }
    }

    /// Front lines blue, back lines green, lines already on a card marked.
    /// Box colors in card mode mean faces only: Front blue, Back pink, the rest gray.
    /// (Never green or purple, the text and math colors, or a picked line would look
    /// like its kind changed.)
    static let frontColor = UIColor.systemBlue
    static let backColor = UIColor.systemPink

    func highlights(on page: NoteEditorModel) -> [LineHighlight] {
        let draft = draft(on: page)
        return page.lines.indices.compactMap { index in
            guard let stroke = page.lines[index].strokeIndices.first else { return nil }
            switch draft.face(of: index) {
            case .front: return LineHighlight(stroke: stroke, tint: Self.frontColor, title: "Front")
            case .back: return LineHighlight(stroke: stroke, tint: Self.backColor, title: "Back")
            case nil:
                let used = page.key(ofLine: index).map { usedLineKeys.contains($0.value) } == true
                return LineHighlight(stroke: stroke, badge: used ? "▣ card" : nil, isNeutral: true)
            }
        }
    }

    // MARK: - Faces

    func text(of face: CardDraft.Face, on page: NoteEditorModel) -> String {
        let lines = lines(of: face, on: page)
        return CardDraft.text(of: Set(lines.indices), lines: lines, page: page.page)
    }

    /// The face's handwriting, moved to the origin, as `PKDrawing` data.
    func ink(of face: CardDraft.Face, on page: NoteEditorModel) -> Data? {
        guard keepsHandwriting else { return nil }
        let ids = strokes(of: face, on: page)
        let picked = page.drawing.strokes.filter { ids.contains(StrokeID($0)) }
        guard !picked.isEmpty else { return nil }
        let drawing = PKDrawing(strokes: picked)
        let margin: CGFloat = 8
        let moved = drawing.transformed(using: CGAffineTransform(translationX: margin - drawing.bounds.minX,
                                                                 y: margin - drawing.bounds.minY))
        return moved.dataRepresentation()
    }

    // MARK: - Adding

    /// Makes the card from the selection, adds it to the chosen set (or a new one), and
    /// clears the selection for the next card.
    @discardableResult
    func addCard(from page: NoteEditorModel, sets: [ProblemSet], context: ModelContext) throws -> Problem {
        let set: ProblemSet
        if let id = setID, let chosen = sets.first(where: { $0.id == id }) {
            set = chosen
        } else {
            set = ProblemSet(title: page.note.displayTitle)
            context.insert(set)
            setID = set.id
        }
        let card = Problem(front: text(of: .front, on: page),
                           back: text(of: .back, on: page),
                           sortIndex: (set.problems.map(\.sortIndex).max() ?? -1) + 1)
        card.frontInk = ink(of: .front, on: page)
        card.backInk = ink(of: .back, on: page)
        card.sourceNoteID = page.note.id
        // The page's lines wholly on the card, for their "on a card" marks.
        let used = strokes(of: .front, on: page).union(strokes(of: .back, on: page))
        let strokes = page.drawing.strokes
        let keys = page.lines.indices.filter { index in
            let line = page.lines[index].strokeIndices.filter(strokes.indices.contains)
            return !line.isEmpty && line.allSatisfy { used.contains(StrokeID(strokes[$0])) }
        }.compactMap { page.key(ofLine: $0)?.value }
        card.sourceLineKeys = keys
        card.set = set
        context.insert(card)
        set.updatedAt = .now
        try context.save()

        usedLineKeys.formUnion(keys)
        addedCount += 1
        lastAddedTo = set.title
        clearSelection()
        syncReading(on: page)
        Log.persistence.info("Added a card from a note to \(set.title, privacy: .private)")
        return card
    }

    /// Loads which of the note's lines are already on cards.
    func loadUsedLines(of note: Note, context: ModelContext) {
        let id: UUID? = note.id
        let cards = (try? context.fetch(FetchDescriptor<Problem>(predicate: #Predicate { $0.sourceNoteID == id }))) ?? []
        usedLineKeys = Set(cards.flatMap { $0.sourceLineKeys ?? [] })
    }
}

/// The tray at the bottom of a note in card mode: which face taps go to, both faces as
/// they'll appear, the set, and Add.
struct CardTray: View {
    let maker: NoteCardMaker
    let page: NoteEditorModel
    let onDone: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ProblemSet.title) private var sets: [ProblemSet]
    @State private var error: String?

    var body: some View {
        @Bindable var maker = maker
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ViewThatFits(in: .horizontal) {
                    Label("Make Cards", systemImage: "rectangle.stack.badge.plus")
                        .lineLimit(1)
                    Image(systemName: "rectangle.stack.badge.plus")
                        .accessibilityLabel("Make Cards")
                }
                .font(.headline)
                Spacer(minLength: 0)
                Picker("Pick by", selection: $maker.tool) {
                    ForEach(NoteCardMaker.Tool.allCases) { tool in
                        Label(tool.title, systemImage: tool.systemImage).tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .scenarioControl("Lines tool", selected: maker.tool == .lines) { maker.tool = .lines }
                .scenarioControl("Box tool", selected: maker.tool == .box) { maker.tool = .box }
                Picker("Picks go to", selection: $maker.target) {
                    Text("Front").tag(CardDraft.Face.front)
                    Text("Back").tag(CardDraft.Face.back)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .scenarioControl("Front", selected: maker.target == .front) { maker.target = .front }
                .scenarioControl("Back", selected: maker.target == .back) { maker.target = .back }
                Button("Done", action: onDone)
                    .buttonStyle(.glass)
                    .scenarioControl("Done", action: onDone)
            }

            HStack(alignment: .top, spacing: 12) {
                face(.front, title: "Front", tint: Color(NoteCardMaker.frontColor))
                face(.back, title: "Back", tint: Color(NoteCardMaker.backColor))
            }

            HStack(spacing: 12) {
                Picker("Set", selection: $maker.setID) {
                    Text("New Set: \(page.note.displayTitle)").tag(UUID?.none)
                    ForEach(sets) { set in
                        Text(set.title).tag(Optional(set.id))
                    }
                }
                .pickerStyle(.menu)
                .lineLimit(1)
                Spacer(minLength: 0)
                Toggle("Keep Handwriting", isOn: $maker.keepsHandwriting)
                    .fixedSize()
                    .scenarioControl("Keep Handwriting", selected: maker.keepsHandwriting) {
                        maker.keepsHandwriting.toggle()
                    }
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if let message = statusMessage {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .scenarioControl("Status: \(message)") {}
                    }
                    Text(maker.tool.hint)
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .scenarioControl("Hint: \(maker.tool.hint)") {}
                }
                Spacer(minLength: 0)
                Button(action: addCard) {
                    Label("Add Card", systemImage: "plus")
                }
                .fixedSize()
                .buttonStyle(.glassProminent)
                .disabled(!maker.canAdd(on: page))
                .scenarioControl("Add Card", enabled: maker.canAdd(on: page), action: addCard)
            }
        }
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .alert("Couldn't Add the Card", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .task(id: page.note.id) {
            maker.loadUsedLines(of: page.note, context: modelContext)
            if let id = maker.setID, !sets.contains(where: { $0.id == id }) { maker.setID = nil }
        }
    }

    private func addCard() {
        do {
            try maker.addCard(from: page, sets: sets, context: modelContext)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var statusMessage: String? {
        let frontEmpty = maker.isEmpty(.front, on: page)
        let backEmpty = maker.isEmpty(.back, on: page)
        if maker.isPending(on: page) { return "Reading handwriting…" }
        if maker.emptyBoxDrawn { return "That box has no handwriting in it." }
        if frontEmpty && backEmpty {
            if let set = maker.lastAddedTo {
                return "Added \(maker.addedCount) \(maker.addedCount == 1 ? "card" : "cards") to \(set)."
            }
            return maker.tool == .lines ? "Tap lines for the front." : "Box handwriting for the front."
        }
        if frontEmpty { return "Pick something for the front." }
        return nil
    }

    private func face(_ face: CardDraft.Face, title: String, tint: Color) -> some View {
        let text = maker.text(of: face, on: page)
        let ink = maker.ink(of: face, on: page)
        let isTarget = maker.target == face
        let isEmpty = maker.isEmpty(face, on: page)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Group {
                if isEmpty {
                    Text(isTarget ? (maker.tool == .lines ? "Tap lines on the page" : "Drag a box on the page")
                                  : "Switch to \(title) to add to it")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    ScrollView {
                        CardFaceView(text: text, ink: ink)
                            .padding(8)
                    }
                    .frame(maxHeight: 160)
                }
            }
            .background(Color.white, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(isTarget ? 0.9 : 0.3),
                                                               lineWidth: isTarget ? 2 : 1))
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .onTapGesture { maker.target = face }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) face")
        .accessibilityValue(isEmpty ? "empty" : CardText.summary(text))
        .accessibilityAddTraits(isTarget ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Picked lines and boxes go to this face.")
        .accessibilityAction { maker.target = face }
        .scenarioControl("\(title) face", selected: isTarget) { maker.target = face }
    }
}
