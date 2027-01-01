import Foundation
@testable import MathDBCore
import Testing

struct ReaderToolsTests {
    private func action(_ name: String, _ input: JSONValue) throws -> ReaderAction {
        try #require(ReaderTools.calls(in: [["type": "tool_use", "id": "t", "name": .string(name), "input": input]]).first).action.get()
    }

    @Test func readsWhatClaudeAsksFor() throws {
        #expect(try action("create_cards", ["cards": [["front": " What is $x$? ", "back": "4", "position": 43]]])
                == .createCards([.init(front: "What is $x$?", back: "4", page: 42)], set: nil))
        #expect(try action("update_cards", ["cards": [["id": "a", "back": "5"]]]) == .updateCards([.init(id: "a", front: nil, back: "5")]))
        #expect(try action("find_cards", [:]) == .findCards(query: nil, set: nil))
        #expect(try action("create_postils", ["postils": [["text": "Why?", "quote": "two vectors"]]])
                == .createPostils([.init(text: "Why?", page: nil, quote: "two vectors")]))
        #expect(try action("delete_postils", ["ids": ["a", "b"]]) == .deletePostils(["a", "b"]))
    }

    @Test(arguments: [("create_cards", ["cards": []]), ("create_cards", ["cards": [["front": "x"]]]), ("create_cards", [:]),
                      ("create_cards", ["cards": [["front": "x", "back": "y", "position": 0]]]),
                      ("update_cards", ["cards": [["id": "a"]]]), ("delete_cards", ["ids": [1]]), ("update_postils", ["postils": [["id": "a", "text": " "]]]),
                      ("rm", [:])] as [(String, JSONValue)])
    func saysWhatsWrong(name: String, input: JSONValue) {
        #expect(throws: ReaderTools.Problem.self) { try action(name, input) }
    }

    @Test func refusesTooMany() {
        #expect(throws: ReaderTools.Problem.self) { try action("delete_cards", ["ids": .array(Array(repeating: "a", count: 51))]) }
    }

    @Test func everyToolIsReadable() throws {
        let names = try #require(ReaderTools.definitions.array).compactMap { $0["name"]?.string }
        #expect(names.count == 8 && Set(names).count == 8)
        for name in names {
            let call = ReaderTools.calls(in: [["type": "tool_use", "id": "t", "name": .string(name), "input": [:]]]).first
            if case .failure(let problem) = call?.action { #expect(!problem.message.contains("no tool")) }
        }
    }

    @Test func onlyDeletingAsksFirst() {
        #expect(ReaderAction.deleteCards(["a"]).deletes && ReaderAction.deletePostils(["a"]).deletes)
        #expect(!ReaderAction.updateCards([]).deletes)
    }

    @Test func resultsGoBackByID() {
        let message = ReaderTools.message([("t", "Made 1 card.", false), ("u", "No.", true)])
        #expect(message["role"] == "user" && message["content"]?.array?.map { $0["tool_use_id"]?.string } == ["t", "u"])
        #expect(message["content"]?.array?.last?["is_error"] == true)
    }

    @Test func conversationsWithoutToolsAreUnchanged() {
        let plain = ClaudeRequest.body(model: "m", instructions: "i", messages: [])
        #expect(JSONValue(data: plain)?["tools"] == nil)
        #expect(JSONValue(data: ClaudeRequest.body(model: "m", instructions: "i", tools: ReaderTools.definitions, messages: []))?["tools"]?.array?.count == 8)
    }
}
