import Foundation
import OSLog
import SwiftData

/// The app's stored data, version 1: notes and problem sets.
///
/// Every SwiftData model must be listed here. When a model changes in a way SwiftData
/// can't migrate on its own (renaming or retyping a property, splitting a model):
/// 1. Copy the current model classes into this enum as nested types, freezing V1.
/// 2. Add `MathDBSchemaV2` with the new models and append it to `MathDBMigrationPlan`,
///    with a `MigrationStage` describing the change.
/// Adding a property with a default value (as `Note.penModeRaw` was), adding a model
/// (`ReviewLog`, `Folder`, with optional `Note.folder` / `PDFItem.folder`; `PDFMark`, with `PDFItem.marks`;
/// `ChatConversation`, with `PDFItem.conversations`; `Postil`, with `PDFItem.postils`), removing a property, or renaming a property with `@Attribute(originalName:)` (as
/// `Problem.front` was) are lightweight changes SwiftData handles without a new version.
/// A new *struct* property must be optional (see `Problem.storedSchedule`): SwiftData
/// stores a struct's fields as columns and won't fill them in for existing rows, so a
/// non-optional one fails to open older stores. Test with an old store before shipping.
enum MathDBSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Note.self, ProblemSet.self, Problem.self, ReviewLog.self, PDFItem.self, Folder.self, PDFMark.self,
         ChatConversation.self, ChatMessage.self, Postil.self]
    }
}

enum MathDBMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [MathDBSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

extension ModelContainer {
    /// The app's container, on disk, with the migration plan.
    static func mathDB() throws -> ModelContainer {
        let container = try ModelContainer(for: Schema(versionedSchema: MathDBSchemaV1.self),
                                           migrationPlan: MathDBMigrationPlan.self)
        try upgradeCardText(in: container)
        return container
    }

    /// Cards made before card text stored the front as bare LaTeX; card text puts it in
    /// `$$…$$` so it still renders as a displayed equation. Runs once per card.
    static func upgradeCardText(in container: ModelContainer) throws {
        let context = ModelContext(container)
        let legacy = try context.fetch(FetchDescriptor<Problem>(predicate: #Predicate { $0.textFormat == 0 }))
        guard !legacy.isEmpty else { return }
        for card in legacy {
            let latex = card.front.trimmingCharacters(in: .whitespacesAndNewlines)
            card.front = latex.isEmpty ? "" : "$$\(latex)$$"
            card.textFormat = 1
        }
        try context.save()
        Log.persistence.info("Upgraded \(legacy.count) cards to card text")
    }
}
