import Foundation

/// What Claude can do with the reader's cards and postils.
public enum ReaderAction: Equatable, Sendable {
    public struct NewCard: Equatable, Sendable {
        public var front: String
        public var back: String
        /// Counting from 0.
        public var page: Int?
    }

    public struct CardChange: Equatable, Sendable {
        public var id: String
        /// Nil leaves a side as it is.
        public var front: String?
        public var back: String?
    }

    public struct NewPostil: Equatable, Sendable {
        public var text: String
        /// Counting from 0; nil for the page that's open.
        public var page: Int?
        /// The words on the page to link it to.
        public var quote: String?
    }

    public struct PostilChange: Equatable, Sendable {
        public var id: String
        public var text: String
    }

    case findCards(query: String?, set: String?)
    case createCards([NewCard], set: String?)
    case updateCards([CardChange])
    case deleteCards([String])
    case findPostils(query: String?)
    case createPostils([NewPostil])
    case updatePostils([PostilChange])
    case deletePostils([String])

    public var deletes: Bool {
        switch self {
        case .deleteCards, .deletePostils: true
        default: false
        }
    }
}

/// The tools as Claude is told about them, and what it asks for read back and checked.
public enum ReaderTools {
    public struct Call: Equatable, Sendable {
        /// Goes back with the result.
        public var id: String
        public var action: Result<ReaderAction, Problem>
    }

    /// Why a call can't be done, in words for Claude.
    public struct Problem: Error, Equatable, Sendable {
        public var message: String
        public init(_ message: String) { self.message = message }
    }

    /// The most cards or postils in one call.
    public static let most = 50

    /// Enough of an id to tell a person's cards apart, and short enough to repeat.
    public static func shortID(_ id: UUID) -> String { String(id.uuidString.prefix(8)).lowercased() }

    /// What Claude asked for in a reply, in order.
    public static func calls(in content: [JSONValue]) -> [Call] {
        content.filter { $0["type"] == "tool_use" }.compactMap { block in
            guard let id = block["id"]?.string, let name = block["name"]?.string else { return nil }
            do throws(Problem) {
                return Call(id: id, action: .success(try action(name, block["input"] ?? [:])))
            } catch {
                return Call(id: id, action: .failure(error))
            }
        }
    }

    /// The message with what came of each call.
    public static func message(_ results: [(id: String, text: String, isError: Bool)]) -> JSONValue {
        ["role": "user", "content": .array(results.map { result in
            ["type": "tool_result", "tool_use_id": .string(result.id), "content": .string(result.text), "is_error": .bool(result.isError)]
        })]
    }

    private static func action(_ name: String, _ input: JSONValue) throws(Problem) -> ReaderAction {
        func text(_ key: String, in value: JSONValue) -> String? {
            value[key]?.string.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        func needed(_ key: String, in value: JSONValue) throws(Problem) -> String {
            guard let found = text(key, in: value) else { throw Problem("\(key) is missing or empty.") }
            return found
        }
        func list(_ key: String) throws(Problem) -> [JSONValue] {
            guard let items = input[key]?.array, !items.isEmpty else { throw Problem("\(key) must be a list with something in it.") }
            guard items.count <= most else { throw Problem("At most \(most) at a time.") }
            return items
        }
        func ids() throws(Problem) -> [String] {
            let ids = try list("ids").compactMap(\.string)
            guard ids.count == input["ids"]?.array?.count else { throw Problem("ids must be strings.") }
            return ids
        }
        func page(in value: JSONValue) throws(Problem) -> Int? {
            guard let page = value["position"], page != .null else { return nil }
            guard let number = page.integer, number >= 1 else { throw Problem("position must be a whole number from 1.") }
            return number - 1
        }

        switch name {
        case "find_cards": return .findCards(query: text("query", in: input), set: text("set", in: input))
        case "create_cards":
            var cards: [ReaderAction.NewCard] = []
            for card in try list("cards") {
                cards.append(.init(front: try needed("front", in: card), back: try needed("back", in: card), page: try page(in: card)))
            }
            return .createCards(cards, set: text("set", in: input))
        case "update_cards":
            var changes: [ReaderAction.CardChange] = []
            for card in try list("cards") {
                let change = ReaderAction.CardChange(id: try needed("id", in: card), front: text("front", in: card), back: text("back", in: card))
                guard change.front != nil || change.back != nil else { throw Problem("Give a new front or back for \(change.id).") }
                changes.append(change)
            }
            return .updateCards(changes)
        case "delete_cards": return .deleteCards(try ids())
        case "find_postils": return .findPostils(query: text("query", in: input))
        case "create_postils":
            var postils: [ReaderAction.NewPostil] = []
            for postil in try list("postils") {
                postils.append(.init(text: try needed("text", in: postil), page: try page(in: postil), quote: text("quote", in: postil)))
            }
            return .createPostils(postils)
        case "update_postils":
            var changes: [ReaderAction.PostilChange] = []
            for postil in try list("postils") { changes.append(.init(id: try needed("id", in: postil), text: try needed("text", in: postil))) }
            return .updatePostils(changes)
        case "delete_postils": return .deletePostils(try ids())
        default: throw Problem("There's no tool called \(name).")
        }
    }

    // MARK: - Definitions

    /// Kept with each conversation as it began, like its instructions.
    public static let definitions: JSONValue = [
        tool("find_cards", "Lists the reader's flashcards with their ids, and their card sets. Call it before changing or deleting cards, "
             + "and before making cards, to avoid repeating one they have.",
             ["query": string("Only cards with these words on either side. Leave out for all."),
              "set": string("Only cards in the set with this id. Leave out for the cards made from this book.")]),
        tool("create_cards", "Makes flashcards. \(format)",
             ["cards": list(["front": string("The question."), "back": string("The answer."), "position": position], needs: ["front", "back"]),
              "set": string("The id of the set they go in. Leave out for the set this book's cards usually go in.")], needs: ["cards"]),
        tool("update_cards", "Changes what's on flashcards, keeping their study history. \(format)",
             ["cards": list(["id": string("The card's id."), "front": string("The whole new front. Leave out to keep it."),
                             "back": string("The whole new back. Leave out to keep it.")], needs: ["id"])], needs: ["cards"]),
        tool("delete_cards", "Deletes flashcards and their study history, once the reader says yes in the app.", ["ids": ids], needs: ["ids"]),
        tool("find_postils", "Lists the reader's postils (little notes in the margins of this book) with their ids. "
             + "Use it when they ask about postils they haven't attached, not to add to an answer.",
             ["query": string("Only postils with these words. Leave out for all.")]),
        tool("create_postils", "Makes postils in this book. \(format)",
             ["postils": list(["text": string("The note, short enough for a margin."), "position": position,
                               "quote": string("Words on that page to link it to, exactly as printed and without math. Leave out to put it on the whole page.")],
                              needs: ["text"])], needs: ["postils"]),
        tool("update_postils", "Changes the typed text of postils. Their handwriting stays; you can't write or change it. \(format)",
             ["postils": list(["id": string("The postil's id."), "text": string("The whole new text.")], needs: ["id", "text"])], needs: ["postils"]),
        tool("delete_postils", "Deletes postils, once the reader says yes in the app.", ["ids": ids], needs: ["ids"]),
    ]

    private static let format = "Write plain text with KaTeX math as $...$, or $$...$$ on a line of its own; no Markdown."
    private static let ids: JSONValue = ["type": "array", "items": ["type": "string"], "description": "Their ids."]
    private static let position: JSONValue = [
        "type": "integer",
        "description": "The page it's about, by its place in the file: 43 for \"Page 24 (43 of 566)\". Leave out for the page that's open.",
    ]

    private static func string(_ description: String) -> JSONValue { ["type": "string", "description": .string(description)] }

    private static func object(_ properties: [String: JSONValue], needs: [String]) -> JSONValue {
        ["type": "object", "properties": .object(properties), "required": .array(needs.map(JSONValue.string)), "additionalProperties": false]
    }

    private static func list(_ properties: [String: JSONValue], needs: [String]) -> JSONValue {
        ["type": "array", "items": object(properties, needs: needs)]
    }

    private static func tool(_ name: String, _ description: String, _ properties: [String: JSONValue], needs: [String] = []) -> JSONValue {
        ["name": .string(name), "description": .string(description), "input_schema": object(properties, needs: needs),
         // Long lists come as they're written; `action` checks them.
         "eager_input_streaming": true]
    }
}
