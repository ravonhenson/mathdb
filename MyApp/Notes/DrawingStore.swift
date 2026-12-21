import Foundation
import PencilKit

/// Saves the note's handwriting to a file on this device, so it survives the app
/// being closed. Nothing is sent anywhere. Recognized LaTeX isn't stored; it is
/// recomputed from the ink.
struct DrawingStore {
    /// The on-disk format. Files from earlier versions also hold a `latex` key, which is ignored.
    private struct Saved: Codable {
        var drawing: Data
    }

    let fileURL: URL

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "MathInput/current.plist")) {
        self.fileURL = fileURL
    }

    /// Returns the saved drawing, or `nil` if there's none or it can't be read.
    func load() -> PKDrawing? {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? PropertyListDecoder().decode(Saved.self, from: data) else {
            return nil
        }
        return try? PKDrawing(data: saved.drawing)
    }

    func save(_ drawing: PKDrawing) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(Saved(drawing: drawing.dataRepresentation()))
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
