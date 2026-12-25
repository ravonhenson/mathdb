import OSLog
import Foundation
import MathDBCore

/// Saves each note's line readings, so a note that opens again shows them at once
/// instead of re-reading every line.
///
/// Readings are derived from the ink and can always be rebuilt, so they live in the
/// Caches directory (which iOS may clear when storage is low), not in the note's
/// SwiftData record. Keyed by `LineKey`, which includes the recognizer version, so a
/// new model never reuses an old reading.
nonisolated enum ReadingStore {
    private struct Entry: Codable {
        var key: LineKey
        var reading: LineReading
    }

    private static var directory: URL {
        URL.cachesDirectory.appending(path: "Readings", directoryHint: .isDirectory)
    }

    private static func file(for note: UUID) -> URL {
        directory.appending(path: "\(note.uuidString).json")
    }

    /// The saved readings for a note; empty if there are none or they can't be read.
    @concurrent
    static func load(note: UUID) async -> [LineKey: LineReading] {
        guard let data = try? Data(contentsOf: file(for: note)) else { return [:] }
        do {
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            return Dictionary(entries.map { ($0.key, $0.reading) }, uniquingKeysWith: { _, last in last })
        } catch {
            Log.persistence.error("Discarding unreadable readings for \(note): \(error)")
            return [:]
        }
    }

    /// Replaces a note's saved readings. Failures are only logged: the cache is optional.
    @concurrent
    static func save(_ readings: [LineKey: LineReading], note: UUID) async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let entries = readings.map { Entry(key: $0.key, reading: $0.value) }
            try JSONEncoder().encode(entries).write(to: file(for: note), options: .atomic)
        } catch {
            Log.persistence.error("Couldn't save readings for \(note): \(error)")
        }
    }

    static func remove(note: UUID) {
        try? FileManager.default.removeItem(at: file(for: note))
        try? FileManager.default.removeItem(at: correctionsFile(for: note))
    }

    // MARK: - Corrections

    /// Readings the user typed in. Unlike readings they can't be rebuilt from the ink,
    /// so they live in Application Support, which iOS doesn't clear.
    private static var correctionsDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "LineCorrections", directoryHint: .isDirectory)
    }

    private static func correctionsFile(for note: UUID) -> URL {
        correctionsDirectory.appending(path: "\(note.uuidString).json")
    }

    /// The readings the user typed in for a note's lines; empty if there are none.
    @concurrent
    static func loadCorrections(note: UUID) async -> [LineKey: LineReading] {
        guard let data = try? Data(contentsOf: correctionsFile(for: note)) else { return [:] }
        do {
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            return Dictionary(entries.map { ($0.key, $0.reading) }, uniquingKeysWith: { _, last in last })
        } catch {
            Log.persistence.error("Discarding unreadable corrections for \(note): \(error)")
            return [:]
        }
    }

    /// Replaces a note's corrections.
    @concurrent
    static func saveCorrections(_ corrections: [LineKey: LineReading], note: UUID) async {
        do {
            if corrections.isEmpty {
                try? FileManager.default.removeItem(at: correctionsFile(for: note))
                return
            }
            try FileManager.default.createDirectory(at: correctionsDirectory, withIntermediateDirectories: true)
            let entries = corrections.map { Entry(key: $0.key, reading: $0.value) }
            try JSONEncoder().encode(entries).write(to: correctionsFile(for: note), options: .atomic)
        } catch {
            Log.persistence.error("Couldn't save corrections for \(note): \(error)")
        }
    }
}
