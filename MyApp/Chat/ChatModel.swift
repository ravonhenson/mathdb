import CryptoKit
import Foundation
import MathDBCore
import Observation
import OSLog
import SwiftData
import UIKit
import WebKit

/// What's open in the reader as a message is sent.
struct PageView: Sendable {
    var context: ReadingContext
    /// JPEG.
    var picture: Data
    /// The part asked about, if any. JPEG.
    var partPicture: Data?
    /// The same for the same page with the same handwriting, so a picture goes only once.
    var pictureID: String
    /// The postils the reader attached.
    var postils: [AttachedPostil] = []
}

/// A postil going with a message.
struct AttachedPostil: Sendable {
    var note: PostilNote
    /// Nil without handwriting. The ID is the same for the same handwriting, so its picture goes only once.
    var ink: (id: String, jpeg: Data)?
}

/// Part of a page to ask about, circled or selected.
struct AskedPart: Equatable, Sendable {
    /// Counting from 0.
    var pageIndex: Int
    var page: BookPageNumber
    /// Page points from the page's top left.
    var area: CGRect
    /// Empty where the page has none (a figure, a scan).
    var text: String
    /// PNG, to show in the panel.
    var preview: Data?

    /// To keep with the message: at most 600 pixels wide.
    var smallPreview: Data? {
        guard let image = preview.flatMap(UIImage.init(data:)), image.size.width > 0 else { return nil }
        let scale = min(1, 600 / (image.size.width * image.scale))
        let size = CGSize(width: image.size.width * image.scale * scale, height: image.size.height * image.scale * scale)
        return image.preparingThumbnail(of: size)?.jpegData(compressionQuality: 0.8)
    }
}

/// The conversation beside a PDF.
@MainActor
@Observable
final class ChatModel {
    struct Entry: Equatable, Encodable {
        var id: String
        var isFromClaude: Bool
        var text: String
        var note: String
        var isStreaming = false
        var hasPicture = false
        /// A line saying what Claude did, in `note`.
        var isAction = false
    }

    /// Asking the reader before Claude deletes something.
    struct PendingDeletion {
        var details: ReaderToolbox.Deletion
        fileprivate var answer: CheckedContinuation<Bool, Never>
    }

    private(set) var conversation: ChatConversation?
    var draft = ""
    /// Goes with the next message.
    var part: AskedPart?
    /// The postils that go with the next message.
    private(set) var postils: [UUID] = []
    private(set) var isReplying = false
    /// Why there's no reply to the last message.
    private(set) var problem: String?
    private(set) var entries: [Entry] = []
    private(set) var deletion: PendingDeletion?

    /// The page the transcript is drawn on, kept while the panel is closed.
    @ObservationIgnored var page: WebPage?
    /// The messages whose pictures that page has.
    @ObservationIgnored var picturesShown: Set<String> = []

    @ObservationIgnored private let item: PDFItem
    @ObservationIgnored private let store: ModelContext
    /// Gathers what's open in the reader, or the part asked about, with handwriting or without, and the postils attached.
    @ObservationIgnored private let look: (_ part: AskedPart?, _ includesWriting: Bool, _ postils: [UUID]) async throws -> PageView
    /// Changes the reader's cards and postils for Claude.
    @ObservationIgnored private let toolbox: () -> ReaderToolbox
    /// What went with the message being answered, in case Stop gives it back.
    @ObservationIgnored private var sentPart: AskedPart?
    @ObservationIgnored private var sentPostils: [UUID] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Stop was tapped, rather than the reader closing.
    @ObservationIgnored private var isStopping = false

    init(item: PDFItem, store: ModelContext, look: @escaping (AskedPart?, Bool, [UUID]) async throws -> PageView,
         toolbox: @escaping () -> ReaderToolbox) {
        self.item = item
        self.store = store
        self.look = look
        self.toolbox = toolbox
        show(conversations.first)
    }

    /// The latest first.
    var conversations: [ChatConversation] { item.conversations.sorted { $0.updatedAt > $1.updatedAt } }

    /// A message that was never answered: a failure, or the app closed meanwhile.
    var canTryAgain: Bool { !isReplying && conversation?.inOrder.last?.isFromClaude == false }

    var canSend: Bool { !isReplying && !draft.allSatisfy(\.isWhitespace) }

    // MARK: - Choices

    private static let modelKey = "chat.model"

    /// For this conversation; new ones start with the last choice.
    var model: ClaudeModel {
        get { conversation.flatMap { ClaudeModel(rawValue: $0.modelID) } ?? newModel }
        set {
            newModel = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.modelKey)
            conversation?.modelID = newValue.rawValue
            save()
        }
    }
    private var newModel = UserDefaults.standard.string(forKey: modelKey).flatMap(ClaudeModel.init) ?? .opus

    /// For this conversation only; off in a new one.
    var includesWriting: Bool {
        get { conversation?.includesWriting ?? newIncludesWriting }
        set {
            if let conversation { conversation.includesWriting = newValue } else { newIncludesWriting = newValue }
            save()
        }
    }
    private var newIncludesWriting = false

    /// The most postils in one message.
    static let mostPostils = 10

    func attach(postil id: UUID) {
        guard !postils.contains(id), postils.count < Self.mostPostils else { return }
        postils.append(id)
    }

    func detach(postil id: UUID) { postils.removeAll { $0 == id } }

    // MARK: - Conversations

    func show(_ conversation: ChatConversation?) {
        guard !isReplying else { return }
        self.conversation = conversation
        problem = nil
        newIncludesWriting = false
        refresh()
    }

    func delete(_ conversation: ChatConversation) {
        guard !isReplying else { return }
        item.conversations.removeAll { $0.id == conversation.id }
        store.delete(conversation)
        save()
        if self.conversation?.id == conversation.id { show(nil) }
    }

    // MARK: - Talking

    func send() {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = part, postils = postils
        draft = ""
        self.part = nil
        self.postils = []
        sentPart = part
        sentPostils = postils
        problem = nil
        isReplying = true
        task = Task {
            do {
                var view = try await look(part, includesWriting, postils)
                let conversation = conversation ?? start()
                let isNew = !conversation.messages.contains { $0.pictureID == view.pictureID }
                let inkSent = Set(conversation.messages.flatMap { $0.postilPictureIDs.split(separator: ",").map(String.init) })
                view.context.postils = view.postils.map { postil in
                    .init(note: postil.note, handwriting: postil.ink.map { inkSent.contains($0.id) ? .sentEarlier : .picture($0.jpeg) } ?? .none)
                }
                let place = part == nil ? "Page \(view.context.page.short)" : "About part of page \(view.context.page.short)"
                let count = view.postils.count
                let message = ChatMessage(position: conversation.messages.count, isFromClaude: false,
                                   body: view.context.message(text, picture: isNew ? view.picture : nil,
                                                              partPicture: view.partPicture), text: text,
                                   note: count == 0 ? place : "\(place) · \(count == 1 ? "1 postil" : "\(count) postils")", pictureID: isNew ? view.pictureID : nil, preview: part?.smallPreview)
                message.postilPictureIDs = view.postils.compactMap(\.ink?.id).joined(separator: ",")
                append(message)
                await answer(conversation)
            } catch {
                problem = error.localizedDescription
                if draft.isEmpty { draft = text }
                if self.part == nil { self.part = part }
                if self.postils.isEmpty { self.postils = postils }
                finish()
            }
        }
    }

    func tryAgain() {
        guard canTryAgain, let conversation else { return }
        problem = nil
        isReplying = true
        task = Task { await answer(conversation) }
    }

    func stop() {
        isStopping = true
        task?.cancel()
    }

    /// Ends a reply under way; its message can be tried again later.
    func close() { task?.cancel() }

    private func start() -> ChatConversation {
        let new = ChatConversation(model: newModel)
        new.includesWriting = newIncludesWriting
        store.insert(new)
        item.conversations.append(new)
        conversation = new
        return new
    }

    /// The most times Claude may use tools before it has to have answered.
    private static let mostRounds = 12

    /// Gets Claude's reply, doing what it asks for on the way.
    private func answer(_ conversation: ChatConversation) async {
        var reply = ClaudeReply()
        do {
            guard let key = ClaudeAccount.shared.key else { throw ClaudeError.notConnected }
            for round in 1... {
                reply = ClaudeReply()
                show(reply)
                let body = await Self.body(model: conversation.modelID, instructions: conversation.instructions, tools: conversation.toolsData,
                                           messages: conversation.inOrder.map(\.body))
                guard body.count < ClaudeRequest.maxBytes else { throw ClaudeError.full }
                for try await update in ClaudeClient.reply(to: body, key: key) {
                    reply = update
                    show(reply)
                }
                if Task.isCancelled { break }
                if reply.stopReason == "refusal" { throw ClaudeError.declined }
                let calls = ReaderTools.calls(in: reply.content)
                // A call that was cut off can't be done, or sent back without a result.
                guard reply.stopReason == "tool_use", !calls.isEmpty else {
                    let isCutOff = reply.stopReason == "max_tokens"
                    guard !reply.text.isEmpty, calls.isEmpty || isCutOff else { throw ClaudeError.cutOff }
                    append(ChatMessage(position: conversation.messages.count, isFromClaude: true,
                                       body: calls.isEmpty ? reply.message : reply.stoppedMessage ?? reply.message, text: reply.text,
                                       note: isCutOff ? "Cut off: the reply was too long." : ""))
                    break
                }
                guard round < Self.mostRounds else { throw ClaudeError.tooManySteps }
                guard await use(calls, from: reply, in: conversation) else { break }
            }
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
        if Task.isCancelled, isStopping { keepStopped(reply, in: conversation) }
        finish()
    }

    /// Does what Claude asked for, and keeps that with what came of it: one can't be sent
    /// back without the other.
    /// - Returns: False if the reader stopped it before anything was done.
    private func use(_ calls: [ReaderTools.Call], from reply: ClaudeReply, in conversation: ChatConversation) async -> Bool {
        let toolbox = toolbox()
        var mayDelete = false
        if let details = toolbox.deletion(of: calls.compactMap { try? $0.action.get() }) {
            mayDelete = await ask(details)
        }
        guard !Task.isCancelled else { return false }
        var results: [(id: String, text: String, isError: Bool)] = [], notes: [String] = []
        for call in calls {
            let outcome: ReaderToolbox.Outcome = switch call.action {
            case .success(let action): toolbox.run(action, mayDelete: mayDelete)
            case .failure(let problem): .init(text: problem.message, isError: true)
            }
            results.append((call.id, outcome.text, outcome.isError))
            if let note = outcome.note, !notes.contains(note) { notes.append(note) }
        }
        append(ChatMessage(position: conversation.messages.count, isFromClaude: true, body: reply.message, text: reply.text))
        let result = ChatMessage(position: conversation.messages.count, isFromClaude: false, body: ReaderTools.message(results), text: "",
                                 note: notes.joined(separator: " · "))
        result.isToolResult = true
        append(result)
        return true
    }

    private func ask(_ details: ReaderToolbox.Deletion) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false) } else { deletion = PendingDeletion(details: details, answer: continuation) }
            }
        } onCancel: {
            Task { @MainActor in self.answerDeletion(false) }
        }
    }

    /// The reader's answer to `deletion`.
    func answerDeletion(_ isYes: Bool) {
        let pending = deletion
        deletion = nil
        pending?.answer.resume(returning: isYes)
    }

    /// After Stop: what Claude had said stays. If that's nothing, the message goes back
    /// to the text field.
    private func keepStopped(_ reply: ClaudeReply, in conversation: ChatConversation) {
        if let message = reply.stoppedMessage {
            append(ChatMessage(position: conversation.messages.count, isFromClaude: true, body: message, text: reply.text, note: "Stopped"))
        } else if let last = conversation.inOrder.last, !last.isFromClaude, !last.isToolResult {
            if draft.isEmpty { draft = last.text }
            if part == nil { part = sentPart }
            if postils.isEmpty { postils = sentPostils }
            conversation.messages.removeAll { $0.id == last.id }
            store.delete(last)
            save()
        }
    }

    private func finish() {
        isReplying = false
        isStopping = false
        sentPart = nil
        sentPostils = []
        task = nil
        refresh()
    }

    @concurrent
    private static func body(model: String, instructions: String, tools: Data, messages: [Data]) async -> Data {
        ClaudeRequest.body(model: model, instructions: instructions, tools: JSONValue(data: tools), messages: messages.compactMap(JSONValue.init(data:)))
    }

    // MARK: - Keeping and showing

    private func append(_ message: ChatMessage) {
        guard let conversation else { return }
        store.insert(message)
        conversation.messages.append(message)
        conversation.updatedAt = .now
        save()
    }

    private func save() {
        guard item.modelContext != nil, !item.isDeleted else { return }
        do {
            try store.save()
        } catch {
            Log.persistence.error("Couldn't save a conversation: \(error)")
        }
    }

    private func refresh() {
        // Steps that said nothing, and looking things up, don't show.
        entries = conversation?.inOrder.filter { $0.isFromClaude || $0.isToolResult ? !($0.text + $0.note).isEmpty : true }.map {
            Entry(id: $0.id.uuidString, isFromClaude: $0.isFromClaude || $0.isToolResult, text: $0.text, note: $0.note,
                  hasPicture: $0.preview != nil, isAction: $0.isToolResult)
        } ?? []
    }

    func picture(of id: String) -> Data? { conversation?.messages.first { $0.id.uuidString == id }?.preview }

    private func show(_ reply: ClaudeReply) {
        refresh()
        entries.append(Entry(id: "reply", isFromClaude: true, text: reply.text, note: "", isStreaming: true))
    }
}
