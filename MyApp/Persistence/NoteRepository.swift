import OSLog
import Foundation
import MathDBCore
import PencilKit
import SwiftData

/// Creates, changes, and deletes notes. Views and the editor go through this rather
/// than touching the model context and the reading cache separately.
struct NoteRepository {
    let context: ModelContext

    /// A new, empty note, in Auto mode.
    @discardableResult
    func create() -> Note {
        let note = Note()
        context.insert(note)
        save()
        return note
    }

    /// Deletes a note and its cached readings.
    func delete(_ note: Note) {
        let id = note.id
        context.delete(note)
        save()
        ReadingStore.remove(note: id)
    }

    /// Writes changes to disk now, rather than waiting for SwiftData's autosave, so
    /// they survive the app being closed right after.
    func save() {
        do {
            try Log.measure("save") { try context.save() }
        } catch {
            Log.persistence.error("Couldn't save: \(error)")
        }
    }
}
