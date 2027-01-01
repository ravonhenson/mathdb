import Foundation
import OSLog

/// Logging and performance signposts, by area. Cheap when nothing is observing:
/// view them live in Console.app (filter by subsystem) or in Instruments' Points of
/// Interest and os_signpost tracks, on a device over the cable or Wi-Fi.
nonisolated enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "mathdb"

    static let layout = Logger(subsystem: subsystem, category: "layout")
    static let recognition = Logger(subsystem: subsystem, category: "recognition")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
    static let chat = Logger(subsystem: subsystem, category: "chat")
    static let export = Logger(subsystem: subsystem, category: "export")

    /// Intervals for the stages in docs/ARCHITECTURE.md's performance budgets:
    /// "segment", "read line", "document", "preview", "save".
    static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)

    /// Runs `body` inside a signposted interval.
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name)
        defer { signposter.endInterval(name, state) }
        return try body()
    }
}
