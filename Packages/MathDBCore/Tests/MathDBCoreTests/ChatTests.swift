import Foundation
import Testing
@testable import MathDBCore

@Suite struct ChatTests {
    private func reply(_ lines: [String]) throws -> ClaudeReply {
        var reply = ClaudeReply()
        for line in lines { try reply.take(line: line) }
        return reply
    }

    private let opening = [
        "event: message_start",
        #"data: {"type":"message_start","message":{"id":"m","content":[],"usage":{"input_tokens":12,"cache_read_input_tokens":900,"output_tokens":1}}}"#,
        #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc="}}"#,
        #"data: {"type":"content_block_stop","index":0}"#,
        "",
        #"data: {"type": "ping"}"#,
        #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
        #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"It's $x"}}"#,
        #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"^2$."}}"#,
    ]

    @Test func buildsAReplyFromItsEvents() throws {
        let reply = try reply(opening + [
            #"data: {"type":"content_block_stop","index":1}"#,
            #"data: {"type":"something_new","index":1}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":40}}"#,
            #"data: {"type":"message_stop"}"#,
        ])
        #expect(reply.text == "It's $x^2$.")
        #expect(reply.isComplete && reply.stopReason == "end_turn")
        #expect(reply.inputTokens == 12 && reply.cachedTokens == 900 && reply.outputTokens == 40)
        // Thinking goes back exactly as it came.
        #expect(reply.message == ["role": "assistant", "content": [
            ["type": "thinking", "thinking": "", "signature": "abc="], ["type": "text", "text": "It's $x^2$."],
        ]])
    }

    @Test func aStoppedReplyKeepsOnlyWhatWasSaid() throws {
        let stopped = try reply(opening)
        #expect(!stopped.isComplete)
        let said: JSONValue = ["role": "assistant", "content": [["type": "text", "text": "It's $x^2$."]]]
        #expect(stopped.stoppedMessage == said)
        #expect(try reply(Array(opening.prefix(5))).stoppedMessage == nil)
    }

    @Test func toolInputIsPutTogether() throws {
        let reply = try reply([
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"search","input":{}}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"query\": \"cro"}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"ss\", \"limit\": 5}"}}"#,
            #"data: {"type":"content_block_stop","index":0}"#,
        ])
        let input: JSONValue = ["query": "cross", "limit": 5]
        #expect(reply.content.first?["input"] == input)
    }

    @Test func anErrorInTheStreamIsThrown() {
        #expect(throws: ClaudeReply.Failure(type: "overloaded_error", message: "Overloaded")) {
            try reply(opening + [#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#])
        }
    }

    @Test func jsonSurvivesTheRoundTrip() {
        let text = #"{"a":[1,2.5,true,null,"x/y"],"b":{"c":"é"}}"#
        #expect(JSONValue(data: Data(text.utf8)).map { String(decoding: $0.data, as: UTF8.self) } == text)
    }

    private func context(pageText: String? = "A vector.", selected: String? = nil, writing: Bool = false) -> ReadingContext {
        ReadingContext(bookTitle: "Linear\nAlgebra", pageCount: 566, page: BookPageNumber(index: 42, label: "24"),
                       sections: ["Chapter 2", "2.3 Products"], pageText: pageText, selectedText: selected, showsWriting: writing)
    }

    private func texts(_ message: JSONValue) -> [String] { message["content"]?.array?.compactMap { $0["text"]?.string } ?? [] }

    @Test func aMessageCarriesThePage() {
        let message = context(selected: "P × Q").message("Why?", picture: Data([1, 2, 3]))
        #expect(message["content"]?.array?.first?["source"]?["data"] == "AQID")
        let texts = texts(message)
        #expect(texts.last == "Why?")
        for piece in ["Book: Linear Algebra", "Page 24 (43 of 566)", "Chapter 2 > 2.3 Products", "P × Q", "A vector."] {
            #expect(texts[0].contains(piece))
        }
        #expect(!texts[0].contains("handwriting"))
        #expect(self.texts(context(writing: true).message("Why?", picture: Data([1])))[0].contains("reader's own"))
        #expect(self.texts(context(pageText: nil).message("Why?", picture: Data([1])))[0].contains("no text"))
    }

    private func note(_ index: Int, _ typed: String, written: String? = nil, quote: String = "") -> PostilNote {
        PostilNote(id: "n\(index)", page: BookPageNumber(index: index, label: "\(index)"), quote: quote, typed: typed, written: written, isOpen: false)
    }

    @Test func onlyAttachedPostilsGoAlong() {
        var context = context()
        #expect(!texts(context.message("Why?", picture: nil))[0].contains("postil"))
        let written = note(3, "", written: "garbled", quote: "product\nof two")
        context.partText = "P × Q"
        context.postils = [.init(note: note(1, "Review this"), handwriting: .none), .init(note: written, handwriting: .picture(Data([3])))]
        let message = context.message("Right?", picture: Data([1]), partPicture: Data([2]))
        #expect(message["content"]?.array?.compactMap { $0["type"]?.string } == ["image", "image", "image", "text", "text"])
        #expect(message["content"]?.array?[2]["source"]?["data"] == "Aw==")
        let reading = texts(message)[0]
        for piece in ["attached these postils", "Review this", "see picture 3", "the second picture shows that part"] {
            #expect(reading.contains(piece), "\(piece)")
        }
        #expect(reading.components(separatedBy: "product of two").count == 2, "each is there once")
        #expect(!reading.contains("garbled"), "the picture goes instead of the app's reading")
        context.postils = [.init(note: written, handwriting: .sentEarlier)]
        let later = context.message("And?", picture: nil)
        #expect(later["content"]?.array?.count == 2 && texts(later)[0].contains("picture is earlier"))
    }

    @Test func tooManyPostilsKeepTheNearest() {
        let notes = (0..<100).map { note($0, String(repeating: "a", count: 1000)) }
        let text = notes.text(near: 50)
        #expect(text.count < 31_000 && text.contains("Page 50 (position 51)") && !text.contains("Page 1 ") && text.contains("more, on pages further away"))
        #expect([note(0, String(repeating: "b", count: 90_000))].text(near: 0).count <= 30_000)
    }

    @Test func aPageAlreadySentIsNotSentAgain() {
        let message = context().message("And then?", picture: nil)
        #expect(message["content"]?.array?.compactMap { $0["type"]?.string } == ["text", "text"])
        #expect(texts(message)[0].contains("earlier in the conversation") && !texts(message)[0].contains("A vector."))
    }

    @Test func aPartOfThePageComesLastWithItsText() {
        var context = context()
        context.partText = "P × Q"
        let kinds = { (message: JSONValue) in message["content"]?.array?.compactMap { $0["type"]?.string } }
        let first = context.message("Why?", picture: Data([1]), partPicture: Data([2]))
        #expect(kinds(first) == ["image", "image", "text", "text"])
        #expect(first["content"]?.array?[1]["source"]?["data"]?.string == "Ag==")
        #expect(texts(first)[0].contains("The first picture shows this page") && texts(first)[0].contains("P × Q"))
        context.partText = ""
        let later = context.message("Why?", picture: nil, partPicture: Data([2]))
        #expect(kinds(later) == ["image", "text", "text"])
        #expect(texts(later)[0].contains("the first picture shows that part. It has no text"))
    }

    @Test func theRequestIsTheSameBytesEachTime() {
        let messages = [context().message("Why?", picture: Data([1]))]
        let body = ClaudeRequest.body(model: "claude-opus-5-6", instructions: "Help.", messages: messages)
        #expect(body == ClaudeRequest.body(model: "claude-opus-5-6", instructions: "Help.", messages: messages))
        let sent = JSONValue(data: body)
        #expect(sent?["messages"]?.array == messages)
        #expect(sent?["stream"] == JSONValue.bool(true))
        #expect(sent?["system"]?.string == "Help.")
    }
}
