import Foundation
import OSLog

/// Debug builds only: a record of what the card composer did, to pull off a device and
/// read (`devicectl device copy from … --source "Library/Application Support/Trace"`).
/// Each event is a line of JSON in trace.jsonl; pictures sent to the math server are
/// saved beside it, named by the event's id.
enum DebugTrace {
    #if DEBUG
    nonisolated(unsafe) static var isEnabled = true
    #else
    static let isEnabled = false
    #endif

    private static let directory = URL.applicationSupportDirectory.appending(path: "Trace", directoryHint: .isDirectory)
    private static let queue = DispatchQueue(label: "mathdb.trace")

    /// Records an event; returns its id (for a picture saved with `save(_:named:)`).
    @discardableResult
    static func event(_ kind: String, _ fields: [String: Any] = [:]) -> String {
        let id = String(UUID().uuidString.prefix(8))
        guard isEnabled else { return id }
        var record = fields
        record["event"] = kind
        record["id"] = id
        record["time"] = ISO8601DateFormatter.string(from: .now, timeZone: .current, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
        queue.async {
            guard var line = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
            line.append(0x0A)
            let file = directory.appending(path: "trace.jsonl")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if let handle = try? FileHandle(forWritingTo: file) {
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                } else {
                    try line.write(to: file)
                }
            } catch {
                Log.persistence.error("Couldn't write the trace: \(error)")
            }
        }
        return id
    }

    static func save(_ data: Data, named name: String) {
        guard isEnabled else { return }
        queue.async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: directory.appending(path: name))
        }
    }
}
