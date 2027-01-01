import Foundation
import MathDBCore
import OSLog
import SwiftData

/// Does what Claude asks for with the reader's cards and postils (`ReaderTools`), and says
/// what came of it: to Claude in words, to the reader in a line in the conversation.
///
/// Everything made or changed is one step to undo in the reader. Deleting waits for the
/// reader's yes (`ChatModel.deletion`).
@MainActor
struct ReaderToolbox {
    struct Outcome {
        /// For Claude.
        var text: String
        var isError = false
        /// For the reader: "Made 3 cards in Linear Algebra". Nil when nothing changed.
        var note: String?
    }

    /// What the reader is asked about before it's deleted.
    struct Deletion: Equatable {
        /// "Delete 2 cards?"
        var title: String
        /// Each of them in short.
        var items: [String]
        /// What goes with them.
        var warning: String
    }

    let controller: PDFReaderController
    let store: ModelContext

    private var item: PDFItem { controller.item }

    // MARK: - Deleting

    /// What these actions would delete; nil if nothing.
    func deletion(of actions: [ReaderAction]) -> Deletion? {
        var cards: [Problem] = [], postils: [PostilContent] = []
        for action in actions {
            switch action {
            case .deleteCards(let ids): cards += (try? found(ids)) ?? []
            case .deletePostils(let ids): postils += (try? foundPostils(ids)) ?? []
            default: break
            }
        }
        guard !cards.isEmpty || !postils.isEmpty else { return nil }
        let counts = [cards.isEmpty ? nil : Self.count(cards.count, "card"), postils.isEmpty ? nil : Self.count(postils.count, "postil")]
        return Deletion(title: "Delete \(counts.compactMap(\.self).joined(separator: " and "))?",
                        items: cards.map { CardText.summary($0.front.isEmpty ? $0.back : $0.front) } + postils.map(\.title),
                        warning: cards.isEmpty ? "You can undo this." : "Their study history goes too. Cards can't be brought back.")
    }

    // MARK: - Doing

    /// - Parameter mayDelete: whether the reader said yes.
    func run(_ action: ReaderAction, mayDelete: Bool) -> Outcome {
        do throws(ReaderTools.Problem) {
            switch action {
            case .findCards(let query, let set): return try findCards(query, set: set)
            case .createCards(let cards, let set): return try create(cards, set: set)
            case .updateCards(let changes): return try update(changes)
            case .createPostils(let postils): return try create(postils)
            case .deleteCards(let ids):
                let cards = try found(ids)
                guard mayDelete else { return Self.declined }
                cards.forEach(store.delete)
                try save()
                return Outcome(text: "Deleted \(Self.count(cards.count, "card")).", note: "Deleted \(Self.count(cards.count, "card"))")
            case .findPostils(let query):
                let notes = controller.postilNotes.filter { Self.matches(query, [$0.quote, $0.typed, $0.written ?? ""]) }
                return Outcome(text: notes.isEmpty ? "No postils." : notes.text(near: controller.currentPage))
            case .updatePostils(let changes):
                var changed: [UUID: PostilContent?] = [:]
                for (change, old) in zip(changes, try foundPostils(changes.map(\.id))) {
                    try checkMath(change.text)
                    var new = old
                    new.text = change.text
                    new.updatedAt = .now
                    changed.updateValue(new, forKey: old.id)
                }
                controller.changePostils(changed)
                return Outcome(text: "Changed \(Self.count(changed.count, "postil")).", note: "Changed \(Self.count(changed.count, "postil"))")
            case .deletePostils(let ids):
                let postils = try foundPostils(ids)
                guard mayDelete else { return Self.declined }
                controller.changePostils(Dictionary(postils.map { ($0.id, nil) }, uniquingKeysWith: { first, _ in first }))
                return Outcome(text: "Deleted \(Self.count(postils.count, "postil")).", note: "Deleted \(Self.count(postils.count, "postil"))")
            }
        } catch {
            return Outcome(text: error.message, isError: true)
        }
    }

    private static let declined = Outcome(text: "The reader said no. Nothing was deleted.", isError: true, note: "Kept everything")

    // MARK: - Cards

    private var cards: [Problem] { (try? store.fetch(FetchDescriptor<Problem>())) ?? [] }
    private var sets: [ProblemSet] { (try? store.fetch(FetchDescriptor<ProblemSet>(sortBy: [SortDescriptor(\.title)]))) ?? [] }

    private func set(_ id: String) throws(ReaderTools.Problem) -> ProblemSet {
        guard let set = sets.first(where: { Self.isCalled(id, $0.id) }) else { throw ReaderTools.Problem("There's no set with the id \(id). find_cards lists them.") }
        return set
    }

    private func found(_ ids: [String]) throws(ReaderTools.Problem) -> [Problem] {
        try Self.pick(ids, from: cards, id: \.id, kind: "card")
    }

    private func findCards(_ query: String?, set setID: String?) throws(ReaderTools.Problem) -> Outcome {
        let inSet: [Problem]
        if let setID {
            inSet = try set(setID).orderedProblems
        } else {
            inSet = cards.filter { $0.pdfSource?.pdfID == item.id }.sorted { $0.createdAt < $1.createdAt }
        }
        let matching = inSet.filter { Self.matches(query, [$0.front, $0.back]) }
        let usual = CardDestination.startingSetID(folder: item.folder)
        var text = "Sets:\n" + (sets.isEmpty ? "(none yet)" : sets.map {
            "- [\(ReaderTools.shortID($0.id))] \($0.title), \(Self.count($0.problems.count, "card"))\($0.id == usual ? " (this book's cards usually go here)" : "")"
        }.joined(separator: "\n"))
        text += "\n\n\(setID == nil ? "Cards made from this book" : "Cards in that set"): \(matching.count)"
        for card in matching.prefix(100) {
            let page = card.pdfSource.flatMap { $0.pdfID == item.id ? ", page \(controller.pageNumber($0.pageIndex).short)" : nil } ?? ""
            let ink = [card.frontInk == nil ? nil : "front", card.backInk == nil ? nil : "back"].compactMap(\.self)
            text += "\n- [\(ReaderTools.shortID(card.id))\(page)]\(ink.isEmpty ? "" : " (has handwriting on its \(ink.joined(separator: " and ")))")"
                + "\n  Front: \(card.front.prefix(2000))\n  Back: \(card.back.prefix(2000))"
        }
        if matching.count > 100 { text += "\n(\(matching.count - 100) more; search for words to narrow it down.)" }
        return Outcome(text: text)
    }

    private func create(_ new: [ReaderAction.NewCard], set setID: String?) throws(ReaderTools.Problem) -> Outcome {
        for card in new {
            try checkMath(card.front)
            try checkMath(card.back)
            try checkPage(card.page)
        }
        var chosen = CardDestination.startingSetID(folder: item.folder)
        if let setID { chosen = try set(setID).id }
        let set = CardDestination.set(chosen, among: sets, itemTitle: item.displayTitle, folder: item.folder, context: store)
        if setID == nil { CardDestination.remember(set.id, folder: item.folder) }
        var index = (set.problems.map(\.sortIndex).max() ?? -1) + 1
        let states = new.map { card in
            defer { index += 1 }
            let page = card.page ?? controller.pageForClaude
            return CardState(id: UUID(), setID: set.id, sortIndex: index, front: card.front, back: card.back, answers: [],
                             source: PDFSource(pdfID: item.id, pageIndex: page, rect: controller.pageRect(page)))
        }
        set.updatedAt = .now
        put(Dictionary(uniqueKeysWithValues: states.map { ($0.id, $0) }))
        try save()
        return Outcome(text: "Made \(Self.count(new.count, "card")) in the set \(set.title): \(states.map { ReaderTools.shortID($0.id) }.joined(separator: ", ")).",
                       note: "Made \(Self.count(new.count, "card")) in \(set.title)")
    }

    private func update(_ changes: [ReaderAction.CardChange]) throws(ReaderTools.Problem) -> Outcome {
        var states: [UUID: CardState?] = [:]
        for (change, card) in zip(changes, try found(changes.map(\.id))) {
            guard var state = CardState(card) else { continue }
            if let front = change.front { try checkMath(front); state.front = front }
            if let back = change.back {
                try checkMath(back)
                state.back = back
                // A written answer is checked against the back: a new back is a new answer.
                if !state.answers.isEmpty { state.answers = CardText.answer(in: back).map { [AcceptedAnswer(latex: $0)] } ?? [] }
            }
            states.updateValue(state, forKey: card.id)
        }
        put(states)
        try save()
        return Outcome(text: "Changed \(Self.count(states.count, "card")).", note: "Changed \(Self.count(states.count, "card"))")
    }

    /// A card's values, to put back with Undo.
    private struct CardState: Equatable {
        var id: UUID
        var setID: UUID
        var sortIndex: Int
        var front: String
        var back: String
        var answers: [AcceptedAnswer]
        var source: PDFSource?

        init(id: UUID, setID: UUID, sortIndex: Int, front: String, back: String, answers: [AcceptedAnswer], source: PDFSource?) {
            self.id = id
            self.setID = setID
            self.sortIndex = sortIndex
            self.front = front
            self.back = back
            self.answers = answers
            self.source = source
        }

        init?(_ card: Problem) {
            guard let set = card.set else { return nil }
            self.init(id: card.id, setID: set.id, sortIndex: card.sortIndex, front: card.front, back: card.back,
                      answers: card.answers, source: card.pdfSource)
        }
    }

    /// Makes, changes or (nil) removes cards, as one step to undo.
    private func put(_ changes: [UUID: CardState?]) {
        let stored = Dictionary(cards.filter { changes.keys.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sets = sets
        var previous: [UUID: CardState?] = [:]
        for (id, state) in changes {
            previous.updateValue(stored[id].flatMap(CardState.init), forKey: id)
            guard let state else {
                if let card = stored[id] { store.delete(card) }
                continue
            }
            if let card = stored[id] {
                card.front = state.front
                card.back = state.back
                card.answers = state.answers
                card.updatedAt = .now
            } else if let set = sets.first(where: { $0.id == state.setID }) {
                let card = Problem(front: state.front, back: state.back, answers: state.answers, sortIndex: state.sortIndex)
                card.id = state.id
                card.pdfSource = state.source
                store.insert(card)
                card.set = set
            }
        }
        // The controller keeps the step, so the step mustn't keep the controller.
        controller.registerUndo { [weak controller, store] in
            guard let controller else { return }
            let toolbox = ReaderToolbox(controller: controller, store: store)
            let now = Dictionary(toolbox.cards.map { ($0.id, CardState($0)) }, uniquingKeysWith: { first, _ in first })
            // A card that was edited or deleted by hand since is left as it is.
            toolbox.put(previous.filter { id, _ in
                let was = changes[id].flatMap(\.self), current = now[id].flatMap(\.self)
                return was?.front == current?.front && was?.back == current?.back && was?.answers == current?.answers
            })
            try? store.save()
        }
    }

    // MARK: - Postils

    private func foundPostils(_ ids: [String]) throws(ReaderTools.Problem) -> [PostilContent] {
        try Self.pick(ids, from: controller.postils, id: \.id, kind: "postil")
    }

    private func create(_ new: [ReaderAction.NewPostil]) throws(ReaderTools.Problem) -> Outcome {
        var made: [UUID: PostilContent?] = [:], lines: [String] = []
        for postil in new {
            try checkMath(postil.text)
            try checkPage(postil.page)
            let page = postil.page ?? controller.pageForClaude
            var content = PostilContent(pageIndex: page, text: postil.text)
            var line = "\(ReaderTools.shortID(content.id)) on page \(controller.pageNumber(page).short)"
            if let quote = postil.quote {
                if let place = controller.find(quote, onPage: page) {
                    content.areas = place.areas
                    content.quote = place.text
                } else {
                    line += " (its words weren't found there, so it's on the whole page)"
                }
            }
            made.updateValue(content, forKey: content.id)
            lines.append(line)
        }
        controller.changePostils(made)
        return Outcome(text: "Made \(lines.joined(separator: "; ")).", note: "Made \(Self.count(new.count, "postil"))")
    }

    // MARK: - Checks

    /// A card or postil must never show a KaTeX error.
    private func checkMath(_ text: String) throws(ReaderTools.Problem) {
        for part in CardText.parts(text) {
            let pieces: [String] = switch part {
            case .equations(let rows): rows
            case .paragraph(let inlines): inlines.compactMap { if case .math(let latex) = $0 { latex } else { nil } }
            default: []
            }
            for latex in pieces {
                if let error = KaTeXCheck.error(latex) { throw ReaderTools.Problem("Nothing was changed: KaTeX can't render \(latex): \(error)") }
            }
        }
    }

    private func checkPage(_ page: Int?) throws(ReaderTools.Problem) {
        guard let page, page >= item.pageCount else { return }
        throw ReaderTools.Problem("Nothing was changed: the book has \(item.pageCount) pages, so there's no position \(page + 1).")
    }

    private func save() throws(ReaderTools.Problem) {
        do {
            try store.save()
        } catch {
            Log.persistence.error("Couldn't save what Claude changed: \(error)")
            throw ReaderTools.Problem("The app couldn't save this.")
        }
    }

    private static func isCalled(_ name: String, _ id: UUID) -> Bool {
        name.count >= 8 && id.uuidString.lowercased().hasPrefix(name.lowercased())
    }

    /// The ones with these ids, in order; all of them or none.
    private static func pick<T>(_ ids: [String], from all: [T], id: (T) -> UUID, kind: String) throws(ReaderTools.Problem) -> [T] {
        var picked: [T] = [], seen = Set<UUID>()
        for name in ids {
            let matches = all.filter { isCalled(name, id($0)) }
            guard let match = matches.first, matches.count == 1 else {
                throw ReaderTools.Problem("Nothing was changed: there's no \(kind) with the id \(name).")
            }
            guard seen.insert(id(match)).inserted else { throw ReaderTools.Problem("Nothing was changed: \(name) is there twice.") }
            picked.append(match)
        }
        return picked
    }

    private static func matches(_ query: String?, _ texts: [String]) -> Bool {
        guard let query else { return true }
        let text = texts.joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains($0) }
    }

    private static func count(_ count: Int, _ kind: String) -> String { count == 1 ? "1 \(kind)" : "\(count) \(kind)s" }
}
