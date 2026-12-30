import Foundation
import MathDBCore
import SwiftData

/// Where cards made from a note or PDF go. In a folder, the folder's own set (made, and
/// named after the folder, with the first card); otherwise the set last used, or a new
/// one with the item's title, shortened (`SetTitle.short`).
@MainActor
enum CardDestination {
    /// The set cards made from something in `folder` go to, once it has one.
    static func folderSet(_ folder: Folder?) -> ProblemSet? {
        folder?.sets.min { $0.createdAt < $1.createdAt }
    }

    /// The set to start on: the folder's, else the last used, else none (a new set).
    static func startingSetID(folder: Folder?) -> UUID? {
        if let folder { return folderSet(folder)?.id }
        return UserDefaults.standard.string(forKey: AppSettings.Key.cardsLastSetID).flatMap(UUID.init(uuidString:))
    }

    /// Remembers a set picked for something not in a folder, to start there next time.
    /// A folder's set isn't remembered: it would follow you into other folders' notes.
    static func remember(_ setID: UUID?, folder: Folder?) {
        guard folder == nil else { return }
        UserDefaults.standard.set(setID?.uuidString, forKey: AppSettings.Key.cardsLastSetID)
    }

    /// What a new set would be called.
    static func newSetTitle(itemTitle: String, folder: Folder?) -> String {
        folder?.displayName ?? SetTitle.short(itemTitle)
    }

    /// The chosen set, or a new one (the folder's, if in one).
    static func set(_ id: UUID?, among sets: [ProblemSet], itemTitle: String, folder: Folder?,
                    context: ModelContext) -> ProblemSet {
        if let id, let chosen = sets.first(where: { $0.id == id }) { return chosen }
        if let existing = folderSet(folder) { return existing }
        let set = ProblemSet(title: newSetTitle(itemTitle: itemTitle, folder: folder))
        set.folder = folder
        context.insert(set)
        return set
    }
}
