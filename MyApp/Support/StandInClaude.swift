#if DEBUG
import Foundation
import MathDBCore

/// Anthropic's API for scenarios, under the real client: nothing leaves the device.
/// Streams `answer` in small pieces, or fails, and keeps what it was sent.
nonisolated final class StandInClaude: URLProtocol, @unchecked Sendable {
    static let goodKey = "sk-ant-stand-in"
    nonisolated(unsafe) static var answer = ""
    /// Tools to use first, one list per request: `["name": …, "input": …]`.
    nonisolated(unsafe) static var calls: [[JSONValue]] = []
    /// Statuses to answer with first, one per request.
    nonisolated(unsafe) static var failures: [Int] = []
    /// Seconds between pieces.
    nonisolated(unsafe) static var delay = 0.01
    /// Ends the next stream halfway, as a lost connection does.
    nonisolated(unsafe) static var cutsOff = false
    nonisolated(unsafe) private(set) static var bodies: [JSONValue] = []
    nonisolated(unsafe) private(set) static var headers: [[String: String]] = []
    nonisolated(unsafe) private var isStopped = false

    static func install() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StandInClaude.self]
        ClaudeClient.session = URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { isStopped = true }

    override func startLoading() {
        let isChat = request.url?.path() == "/v1/messages"
        if isChat {
            Self.headers.append(request.allHTTPHeaderFields ?? [:])
            Self.bodies.append(request.httpBodyStream.flatMap { JSONValue(data: Self.read($0)) } ?? .null)
        }
        let key = request.value(forHTTPHeaderField: "x-api-key")
        if key != Self.goodKey { return fail(401, "authentication_error") }
        guard isChat else { return send(200, "{\"data\":[]}") }
        if !Self.failures.isEmpty { return fail(Self.failures.removeFirst(), "stand_in_error") }

        respond(200)
        event(["type": "message_start", "message": ["usage": ["input_tokens": 10]]])
        event(["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "", "signature": ""]])
        event(["type": "content_block_delta", "index": 0, "delta": ["type": "signature_delta", "signature": "signed"]])
        event(["type": "content_block_stop", "index": 0])
        if !Self.calls.isEmpty { return use(Self.calls.removeFirst()) }
        event(["type": "content_block_start", "index": 1, "content_block": ["type": "text", "text": ""]])
        var pieces: [String] = []
        var rest = Self.answer[...]
        while !rest.isEmpty { pieces.append(String(rest.prefix(7))); rest = rest.dropFirst(7) }
        let cutsOff = Self.cutsOff
        Self.cutsOff = false
        if cutsOff { pieces = Array(pieces.prefix(pieces.count / 2)) }
        next(pieces[...], cutsOff: cutsOff)
    }

    private func use(_ calls: [JSONValue]) {
        for (index, call) in calls.enumerated() {
            let place = JSONValue.integer(index + 1)
            event(["type": "content_block_start", "index": place,
                   "content_block": ["type": "tool_use", "id": .string("call\(index)"), "name": call["name"] ?? "", "input": [:]]])
            let input = String(decoding: (call["input"] ?? [:]).data, as: UTF8.self)
            for piece in [input.prefix(input.count / 2), input.suffix(input.count - input.count / 2)] {
                event(["type": "content_block_delta", "index": place, "delta": ["type": "input_json_delta", "partial_json": .string(String(piece))]])
            }
            event(["type": "content_block_stop", "index": place])
        }
        event(["type": "message_delta", "delta": ["stop_reason": "tool_use"], "usage": ["output_tokens": 20]])
        event(["type": "message_stop"])
        client?.urlProtocolDidFinishLoading(self)
    }

    private func next(_ pieces: ArraySlice<String>, cutsOff: Bool) {
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.delay) { [self] in
            guard !isStopped else { return }
            if let piece = pieces.first {
                event(["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": .string(piece)]])
                return next(pieces.dropFirst(), cutsOff: cutsOff)
            }
            if !cutsOff {
                event(["type": "content_block_stop", "index": 1])
                event(["type": "message_delta", "delta": ["stop_reason": "end_turn"], "usage": ["output_tokens": 20]])
                event(["type": "message_stop"])
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func respond(_ status: Int) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "text/event-stream", "retry-after": "0"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    private func event(_ value: JSONValue) {
        let text = "event: \(value["type"]?.string ?? "")\ndata: \(String(decoding: value.data, as: UTF8.self))\n\n"
        client?.urlProtocol(self, didLoad: Data(text.utf8))
    }

    private func send(_ status: Int, _ body: String) {
        respond(status)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func fail(_ status: Int, _ type: String) {
        send(status, #"{"type":"error","error":{"type":"\#(type)","message":"stand-in \#(status)"}}"#)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[..<count])
        }
    }
}
#endif
