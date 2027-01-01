import Foundation
import MathDBCore
import OSLog

/// The Claude models offered.
nonisolated enum ClaudeModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-6"
    case sonnet = "claude-sonnet-5-6"

    var id: Self { self }

    var title: String {
        switch self {
        case .opus: "Opus 5.6"
        case .sonnet: "Sonnet 5.6"
        }
    }

    /// Next to the title where one is picked.
    var summary: String {
        switch self {
        case .opus: "Best for hard questions"
        case .sonnet: "Half the price"
        }
    }
}

nonisolated enum ClaudeError: LocalizedError, Equatable {
    case notConnected
    case badKey
    case offline
    case busy
    case rateLimited
    case cutOff
    case full
    case declined
    case tooManySteps
    case keychain(OSStatus)
    /// The API's own words.
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: "Claude isn't connected."
        case .badKey: "Anthropic didn't accept this API key."
        case .offline: "Can't reach Claude. Check your internet connection."
        case .busy: "Claude is busy right now."
        case .rateLimited: "Your Claude account has reached a limit. Wait a little, or check its limits in the Claude Console."
        case .cutOff: "The reply was cut off."
        case .full: "This conversation is full. Start a new one to go on."
        case .declined: "Claude declined to answer this."
        case .tooManySteps: "Claude was taking too many steps, so it was stopped. What it did so far is kept."
        case .keychain(let status): "The key couldn't be saved in the Keychain (\(status))."
        case .refused(let message): "Claude couldn't take this message: \(message)"
        }
    }

    init(status: Int, body: JSONValue?) {
        let message = body?["error"]?["message"]?.string ?? "status \(status)"
        switch status {
        case 401: self = .badKey
        case 413: self = .full
        case 429: self = .rateLimited
        case 500...: self = .busy
        default: self = .refused(message)
        }
    }

    init(_ failure: ClaudeReply.Failure) {
        switch failure.type {
        case "overloaded_error", "api_error", "timeout_error": self = .busy
        case "rate_limit_error": self = .rateLimited
        default: self = .refused(failure.message)
        }
    }
}

/// Anthropic's Messages API, called straight from the iPad with the user's own key.
/// There's no official Swift client for it, so this speaks HTTP.
nonisolated enum ClaudeClient {
    private static let base = URL(string: "https://api.anthropic.com/v1/")!
    /// Nothing of a conversation is cached on disk. Scenarios put in a stand-in.
    nonisolated(unsafe) static var session = URLSession(configuration: .ephemeral)

    private static func request(_ path: String, key: String) -> URLRequest {
        // The time without any data; the API sends pings while Claude thinks.
        var request = URLRequest(url: URL(string: path, relativeTo: base)!, timeoutInterval: 120)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return request
    }

    private static func offline(_ error: any Error) -> any Error {
        guard let error = error as? URLError, error.code != .cancelled else { return error }
        Log.chat.error("Claude unreachable: \(error.code.rawValue)")
        return ClaudeError.offline
    }

    /// Lists a model: free, and fails if the key doesn't work.
    @concurrent
    static func check(key: String) async throws {
        // Header values can't hold line breaks or other scripts; such a key is a bad paste.
        guard !key.isEmpty, key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { throw ClaudeError.badKey }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request("models?limit=1", key: key))
        } catch { throw offline(error) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ClaudeError(status: status, body: JSONValue(data: data)) }
    }

    /// The reply so far, several times a second, then whole. Ends early when cancelled.
    static func reply(to body: Data, key: String) -> AsyncThrowingStream<ClaudeReply, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached {
                do {
                    try await stream(body, key: key) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: offline(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @concurrent
    private static func stream(_ body: Data, key: String, update: @Sendable (ClaudeReply) -> Void) async throws {
        var request = request("messages", key: key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = body

        let started = ContinuousClock.now
        let bytes = try await open(request)
        var reply = ClaudeReply()
        var lastUpdate = started
        for try await line in bytes.lines {
            do { try reply.take(line: line) } catch { throw ClaudeError(error) }
            if ContinuousClock.now - lastUpdate > .milliseconds(80) {
                lastUpdate = .now
                update(reply)
            }
        }
        guard reply.isComplete else { throw ClaudeError.cutOff }
        Log.chat.info("""
            Claude replied in \((ContinuousClock.now - started).description, privacy: .public): \(reply.inputTokens) tokens in, \
            \(reply.cachedTokens) cached, \(reply.outputTokens) out, \(body.count) bytes sent
            """)
        update(reply)
    }

    /// Sends the request, trying again twice while Claude is busy. Nothing has been
    /// answered yet at that point, so a retry can't repeat anything.
    private static func open(_ request: URLRequest) async throws -> URLSession.AsyncBytes {
        var attempt = 0
        while true {
            let (bytes, response) = try await session.bytes(for: request)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 200 { return bytes }
            var body = Data()
            for try await byte in bytes { body.append(byte) }
            let error = ClaudeError(status: status, body: JSONValue(data: body))
            Log.chat.error("Claude answered \(status), request \(http?.value(forHTTPHeaderField: "request-id") ?? "-", privacy: .public)")
            let wait = http?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? [1, 3][min(attempt, 1)]
            guard error == .busy || error == .rateLimited, attempt < 2, wait <= 10 else { throw error }
            attempt += 1
            try await Task.sleep(for: .seconds(wait))
        }
    }
}
