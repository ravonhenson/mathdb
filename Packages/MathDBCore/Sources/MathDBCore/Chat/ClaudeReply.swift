import Foundation

/// One reply from Claude, put together from the events it streams in as.
public struct ClaudeReply: Equatable, Sendable {
    public struct Failure: Error, Equatable, Sendable {
        public var type: String
        public var message: String

        public init(type: String, message: String) {
            self.type = type
            self.message = message
        }
    }

    /// The content blocks, as the API sends them.
    public private(set) var content: [JSONValue] = []
    public private(set) var stopReason: String?
    /// Whether the last event arrived. Without it the reply was cut off on the way.
    public private(set) var isComplete = false
    public private(set) var inputTokens = 0
    public private(set) var cachedTokens = 0
    public private(set) var outputTokens = 0
    /// Tool input arrives as pieces of JSON text, by block.
    private var partialInputs: [Int: String] = [:]

    public init() {}

    /// What the reader sees.
    public var text: String { Self.text(of: content) }

    public static func text(of content: [JSONValue]) -> String {
        content.filter { $0["type"] == "text" }.compactMap { $0["text"]?.string }.joined(separator: "\n\n")
    }

    /// The reply as a message to send back with the next one.
    public var message: JSONValue { ["role": "assistant", "content": .array(content)] }

    /// A reply that was stopped partway, or nil if nothing had been said yet. Its thinking
    /// is left out: a block that was cut off can't be sent back.
    public var stoppedMessage: JSONValue? {
        let said = content.filter { $0["type"] == "text" && $0["text"]?.string?.allSatisfy(\.isWhitespace) == false }
        return said.isEmpty ? nil : ["role": "assistant", "content": .array(said)]
    }

    /// Takes one line of the stream. Lines that carry no data, and events this doesn't
    /// know, are skipped.
    public mutating func take(line: String) throws(Failure) {
        guard line.hasPrefix("data:"), let event = JSONValue(data: Data(line.dropFirst(5).utf8)) else { return }
        try take(event)
    }

    public mutating func take(_ event: JSONValue) throws(Failure) {
        switch event["type"]?.string {
        case "message_start":
            count(event["message"]?["usage"])
        case "content_block_start":
            guard let block = event["content_block"], event["index"]?.integer == content.count else { return }
            content.append(block)
        case "content_block_delta":
            guard let index = event["index"]?.integer, content.indices.contains(index), let delta = event["delta"] else { return }
            switch delta["type"]?.string {
            case "text_delta": append(delta["text"], to: "text", at: index)
            case "thinking_delta": append(delta["thinking"], to: "thinking", at: index)
            case "signature_delta": append(delta["signature"], to: "signature", at: index)
            case "input_json_delta": partialInputs[index, default: ""] += delta["partial_json"]?.string ?? ""
            default: break
            }
        case "content_block_stop":
            guard let index = event["index"]?.integer, let json = partialInputs.removeValue(forKey: index),
                  content.indices.contains(index), let input = JSONValue(data: Data(json.utf8)) else { return }
            set(input, for: "input", at: index)
        case "message_delta":
            stopReason = event["delta"]?["stop_reason"]?.string ?? stopReason
            count(event["usage"])
        case "message_stop":
            isComplete = true
        case "error":
            throw Failure(type: event["error"]?["type"]?.string ?? "api_error",
                          message: event["error"]?["message"]?.string ?? "")
        default: break
        }
    }

    /// Counts are running totals.
    private mutating func count(_ usage: JSONValue?) {
        inputTokens = usage?["input_tokens"]?.integer ?? inputTokens
        cachedTokens = usage?["cache_read_input_tokens"]?.integer ?? cachedTokens
        outputTokens = usage?["output_tokens"]?.integer ?? outputTokens
    }

    private mutating func append(_ piece: JSONValue?, to key: String, at index: Int) {
        guard let piece = piece?.string else { return }
        set(.string((content[index][key]?.string ?? "") + piece), for: key, at: index)
    }

    private mutating func set(_ value: JSONValue, for key: String, at index: Int) {
        guard case .object(var block) = content[index] else { return }
        block[key] = value
        content[index] = .object(block)
    }
}
