import Foundation
import MathDBCore
import OSLog
import PencilKit

/// The user's handwriting samples: lines of their ink with the text they really say,
/// kept only when they've turned on "Save Handwriting Samples" in Settings.
///
/// Phase 1 keeps samples on this device: one JSON file per sample in Application
/// Support, left out of backups. The user can export them as InkML (for `ml/`) or delete
/// them all. Nothing is sent anywhere.
nonisolated enum HandwritingSamples {
    enum Key {
        static let enabled = "handwritingSamples.enabled"
        /// When the user agreed, as seconds since 1970.
        static let consentedAt = "handwritingSamples.consentedAt"
        /// Which consent text they agreed to; bump `consentVersion` when it changes.
        static let consentVersion = "handwritingSamples.consentVersion"
    }

    /// The version of the consent text in `SampleConsentView`.
    static let consentVersion = 1

    /// Where the setting is read from. Scenarios swap in their own, so the user's
    /// setting and samples are untouched.
    nonisolated(unsafe) static var defaults = UserDefaults.standard
    nonisolated(unsafe) static var directory = URL.applicationSupportDirectory
        .appending(path: "HandwritingSamples", directoryHint: .isDirectory)

    /// Whether the user has agreed to save samples.
    static var isEnabled: Bool { defaults.bool(forKey: Key.enabled) }

    #if DEBUG
    /// The last export's zip, for scenarios.
    nonisolated(unsafe) static var lastExport: URL?
    #endif

    /// Saves `sample` if the user has agreed to. Returns whether it was saved.
    @discardableResult
    static func record(_ sample: HandwritingSample) -> Bool {
        guard isEnabled, !sample.strokes.isEmpty, !sample.label.isEmpty else { return false }
        do {
            try prepareDirectory()
            let data = try JSONEncoder().encode(sample)
            try data.write(to: directory.appending(path: "\(sample.id.uuidString).json"), options: .atomic)
            Log.persistence.info("Saved a handwriting sample (\(sample.source.rawValue), \(sample.kind.rawValue))")
            return true
        } catch {
            Log.persistence.error("Couldn't save a handwriting sample: \(error)")
            return false
        }
    }

    /// A sample of `strokes` labeled `label`, its points as the recognizer reads them.
    static func sample(of strokes: [PKStroke], label: String, kind: HandwritingSample.Kind,
                       source: HandwritingSample.Source, recognized: String?,
                       recognizerVersion: String) -> HandwritingSample {
        let start = strokes.map(\.path.creationDate).min() ?? .now
        let points = strokes.map { stroke in
            let offset = stroke.path.creationDate.timeIntervalSince(start)
            return stroke.path.map { point in
                let location = point.location.applying(stroke.transform)
                return HandwritingSample.Point(x: Float(location.x), y: Float(location.y),
                                               t: Float(offset + point.timeOffset))
            }
        }
        return HandwritingSample(source: source, kind: kind, label: label, recognized: recognized,
                                 recognizerVersion: recognizerVersion,
                                 strokes: HandwritingSample.normalized(points))
    }

    private static var files: [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
    }

    static var count: Int { files.count }

    /// Every saved sample, oldest first. Unreadable files are skipped.
    static func all() -> [HandwritingSample] {
        files.compactMap { url in
            do {
                return try JSONDecoder().decode(HandwritingSample.self, from: Data(contentsOf: url))
            } catch {
                Log.persistence.error("Skipping unreadable sample \(url.lastPathComponent): \(error)")
                return nil
            }
        }
        .sorted { $0.createdAt < $1.createdAt }
    }

    static func deleteAll() {
        do {
            if FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: directory)
            }
            Log.persistence.info("Deleted all handwriting samples")
        } catch {
            Log.persistence.error("Couldn't delete handwriting samples: \(error)")
        }
    }

    enum ExportError: LocalizedError {
        case noSamples
        case zipFailed(String)

        var errorDescription: String? {
            switch self {
            case .noSamples: "There are no samples to export."
            case .zipFailed(let reason): "Couldn't make the zip file: \(reason)"
            }
        }
    }

    /// Writes every sample as InkML, plus a `manifest.json`, into a zip in the temporary
    /// folder, for the share sheet. `ml/import_samples.py` reads it.
    static func exportArchive() throws -> URL {
        let samples = all()
        guard !samples.isEmpty else { throw ExportError.noSamples }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: .now)
        let name = "handwriting-samples-\(stamp)"
        let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = work.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "samples"), withIntermediateDirectories: true)
        for sample in samples {
            try Data(sample.inkML.utf8).write(to: folder.appending(path: "samples").appending(path: sample.inkMLFileName))
        }
        let manifest = Manifest(format: 1, exportedAt: .now, count: samples.count,
                                samples: samples.map { .init(file: "samples/\($0.inkMLFileName)", kind: $0.kind,
                                                            source: $0.source, points: $0.pointCount) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: folder.appending(path: "manifest.json"))

        // Reading a folder "for uploading" gives a zip of it.
        var zipped: URL?
        var copyError: Error?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zip in
            let destination = work.appending(path: "\(name).zip")
            do {
                try FileManager.default.copyItem(at: zip, to: destination)
                zipped = destination
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw ExportError.zipFailed(error.localizedDescription) }
        guard let zipped else { throw ExportError.zipFailed("no file was made") }
        try? FileManager.default.removeItem(at: folder)
        #if DEBUG
        lastExport = zipped
        #endif
        return zipped
    }

    private struct Manifest: Encodable {
        struct Entry: Encodable {
            var file: String
            var kind: HandwritingSample.Kind
            var source: HandwritingSample.Source
            var points: Int
        }
        var format: Int
        var exportedAt: Date
        var count: Int
        var samples: [Entry]
    }

    private static func prepareDirectory() throws {
        guard !FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Samples stay on this device: not in iCloud backups either.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try url.setResourceValues(values)
    }
}
