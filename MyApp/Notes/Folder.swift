import Foundation
import SwiftData

/// A group of notes and PDFs in the Notes list, such as one course. One level only: the
/// HIG keeps a sidebar to two levels, folder and item.
///
/// Deleting a folder keeps what was in it: its notes and PDFs move to No Folder (there's
/// no Recently Deleted to bring them back from).
@Model
final class Folder {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date.now
    /// Its place in the list, smallest first; people order folders themselves.
    var sortIndex: Int = 0
    @Relationship(deleteRule: .nullify, inverse: \Note.folder) var notes: [Note] = []
    @Relationship(deleteRule: .nullify, inverse: \PDFItem.folder) var pdfs: [PDFItem] = []
    /// The set cards made from this folder's notes and PDFs go to (see `CardDestination`).
    /// Deleting the folder keeps the set and its cards.
    @Relationship(deleteRule: .nullify, inverse: \ProblemSet.folder) var sets: [ProblemSet] = []

    init(name: String, sortIndex: Int) {
        self.name = name
        self.sortIndex = sortIndex
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Folder" : trimmed
    }

    var itemCount: Int { notes.count + pdfs.count }
}

/// Making, ordering and emptying folders.
@MainActor
enum Folders {
    /// A new folder at the end of the list.
    @discardableResult
    static func create(named name: String, after existing: [Folder], in context: ModelContext) -> Folder {
        let folder = Folder(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            sortIndex: (existing.map(\.sortIndex).max() ?? -1) + 1)
        context.insert(folder)
        return folder
    }

    /// Deletes the folder; what was in it moves to No Folder.
    static func delete(_ folder: Folder, in context: ModelContext) {
        for note in folder.notes { note.folder = nil }
        for pdf in folder.pdfs { pdf.folder = nil }
        for set in folder.sets { set.folder = nil }
        context.delete(folder)
    }

    /// Renames the folder, and its set when the set still has the folder's name.
    static func rename(_ folder: Folder, to name: String) {
        for set in folder.sets where set.title == folder.displayName { set.title = name }
        folder.name = name
    }

    /// Puts `folder` at `index` in `ordered` (the folders as listed) and renumbers them.
    static func move(_ folder: Folder, to index: Int, in ordered: [Folder]) {
        var list = ordered.filter { $0.id != folder.id }
        list.insert(folder, at: min(max(index, 0), list.count))
        for (position, item) in list.enumerated() where item.sortIndex != position {
            item.sortIndex = position
        }
    }
}
