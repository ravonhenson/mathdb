import Foundation
import MathDBCore
import SwiftData

/// A conversation with Claude about a PDF. Kept on this iPad and deleted with the PDF.
@Model
final class ChatConversation {
    @Attribute(.unique) var id: UUID
    var pdf: PDFItem?
    var createdAt: Date
    var updatedAt: Date
    var modelID: String
    /// What Claude was told at the start. Never changed after: Claude's earlier thinking
    /// is only good for the conversation exactly as it was.
    var instructions: String
    /// Whether page pictures show the handwriting on them.
    var includesWriting: Bool = false
    /// The tools Claude was given at the start, as JSON; empty for a conversation from before
    /// there were any. Never changed after, like `instructions`.
    var toolsData: Data = Data()
    @Relationship(deleteRule: .cascade, inverse: \ChatMessage.conversation) var messages: [ChatMessage] = []

    init(model: ClaudeModel) {
        id = UUID()
        createdAt = .now
        updatedAt = .now
        modelID = model.rawValue
        instructions = ReadingContext.instructions
        toolsData = ReaderTools.definitions.data
    }

    var inOrder: [ChatMessage] { messages.sorted { $0.position < $1.position } }

    var title: String { inOrder.first?.text ?? "New Conversation" }
}

@Model
final class ChatMessage {
    @Attribute(.unique) var id: UUID
    var conversation: ChatConversation?
    var position: Int
    var isFromClaude: Bool
    /// The message exactly as it was sent to or came from the API, with page pictures.
    @Attribute(.externalStorage) var body: Data
    /// What's shown.
    var text: String
    /// Under the message: the page it was asked from, or that the reply was stopped.
    var note: String
    /// Which page picture it carries, if any (`PageView.pictureID`).
    var pictureID: String?
    /// The part it was about, small, to show with it. JPEG.
    @Attribute(.externalStorage) var preview: Data?
    /// What came of the tools Claude used, sent back to it. Shown as a line of its own.
    var isToolResult: Bool = false
    /// The handwritten postils that went with it (`AttachedPostil.ink`), comma-separated.
    var postilPictureIDs: String = ""

    init(position: Int, isFromClaude: Bool, body: JSONValue, text: String, note: String = "", pictureID: String? = nil,
         preview: Data? = nil) {
        id = UUID()
        self.position = position
        self.isFromClaude = isFromClaude
        self.body = body.data
        self.text = text
        self.note = note
        self.pictureID = pictureID
        self.preview = preview
    }
}
