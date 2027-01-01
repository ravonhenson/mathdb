import GameController
import MathDBCore
import PencilKit
import SwiftUI
import WebKit

/// The conversation with Claude, beside the page. The PDF stays usable meanwhile, and
/// each message goes with the page that's open when it's sent.
///
/// Top to bottom: which conversation this is, the conversation, and one box that holds
/// everything about the next message (what it's about, the words, handwriting, model).
struct ChatPanel: View {
    @Bindable var chat: ChatModel
    let controller: PDFReaderController
    let workspace: WorkspaceModel

    @State private var account = ClaudeAccount.shared
    @State private var showsConversations = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if account.isConnected {
                Group {
                    Group {
                        if chat.entries.isEmpty { welcome } else { ChatTranscript(chat: chat) }
                    }
                    .frame(maxHeight: .infinity)
                    ChatComposer(chat: chat, controller: controller, workspace: workspace)
                }
                // Lines stay short enough to read in full screen.
                .frame(maxWidth: 760)
            } else {
                ClaudeConnectView()
            }
        }
        .background(Color(.systemBackground))
    }

    private var header: some View {
        HStack(spacing: 8) {
            if account.isConnected, !chat.conversations.isEmpty {
                Button { showsConversations = true } label: { title(showsMore: true) }
                    .buttonStyle(.plain)
                    .disabled(chat.isReplying)
                    .accessibilityLabel("Conversations")
                    .accessibilityValue(chat.conversation?.title ?? "New conversation")
                    .popover(isPresented: $showsConversations) {
                        ConversationList(chat: chat).frame(minWidth: 320, minHeight: 360)
                    }
                    .scenarioControl("Show Conversations", enabled: !chat.isReplying) { showsConversations = true }
                    .scenarioControl("Delete Conversation", enabled: !chat.isReplying) {
                        if let conversation = chat.conversation { chat.delete(conversation) }
                    }
            } else {
                title(showsMore: false)
            }
            Spacer(minLength: 0)
            if account.isConnected {
                Button("New Conversation", systemImage: "square.and.pencil") { chat.show(nil) }
                    .disabled(chat.isReplying || chat.conversation == nil)
                    .scenarioControl("New Conversation", enabled: !chat.isReplying) { chat.show(nil) }
            }
            PaneButtons(workspace: workspace, pane: .claude, controller: controller)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(PanelIconButtonStyle())
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
    }

    private func title(showsMore: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text("Claude").font(.headline)
                if showsMore {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            if let conversation = chat.conversation {
                Text(conversation.title).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    /// As much of the introduction as there's room for.
    private var welcome: some View {
        ViewThatFits(in: .vertical) {
            introduction(lines: 2)
            introduction(lines: 1)
            introduction(lines: 0)
            Color.clear
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private func introduction(lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ask about what you're reading").font(.title3.weight(.semibold))
            Group {
                if lines > 0 { Text("Claude can see the page you have open, and can make and change postils and cards for you.") }
                if lines > 1 { Text("To ask about one part, circle it with the lasso or select some text. Attach a postil to ask about that.") }
            }
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }
}

/// A symbol with a full-size target and no border, for the bar of a panel beside the page.
struct PanelIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.4 : 1)
            .hoverEffect()
    }
}

// MARK: - Conversations

/// Every conversation about this PDF, the latest first.
private struct ConversationList: View {
    let chat: ChatModel
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: ChatConversation?

    var body: some View {
        NavigationStack {
            List(chat.conversations) { conversation in
                Button {
                    chat.show(conversation)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(conversation.title).lineLimit(2)
                            Text("\(conversation.inOrder.first?.note ?? "")  ·  \(conversation.updatedAt.formatted(.relative(presentation: .named)))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if conversation.id == chat.conversation?.id {
                            Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Open now")
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .swipeActions { deleteButton(conversation) }
                .contextMenu { deleteButton(conversation) }
            }
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Delete this conversation?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { conversation in
                Button("Delete Conversation", role: .destructive) {
                    chat.delete(conversation)
                    if chat.conversations.isEmpty { dismiss() }
                }
            } message: { _ in
                Text("This can't be undone.")
            }
        }
    }

    private func deleteButton(_ conversation: ChatConversation) -> some View {
        // Not the destructive role: that takes the row away before it's confirmed.
        Button("Delete", systemImage: "trash") { deleting = conversation }.tint(.red)
    }
}

// MARK: - The next message

/// Which postils go with the next message: the open page's first.
private struct PostilPicker: View {
    let chat: ChatModel
    let controller: PDFReaderController
    let page: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let here = controller.postils.filter { $0.pageIndex == page }, others = controller.postils.filter { $0.pageIndex != page }
        NavigationStack {
            List {
                if !here.isEmpty { Section("This Page") { ForEach(here, content: row) } }
                if !others.isEmpty { Section(here.isEmpty ? "In This Book" : "Other Pages") { ForEach(others, content: row) } }
            }
            .navigationTitle("Attach Postils")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.scenarioControl("Done Attaching") { dismiss() }
                }
            }
        }
    }

    private func row(_ postil: PostilContent) -> some View {
        let isOn = chat.postils.contains(postil.id)
        let toggle = { if isOn { chat.detach(postil: postil.id) } else { controller.askAboutPostil(postil.id) } }
        return Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .imageScale(.large)
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    if postil.pageIndex != page {
                        Text("Page \(controller.pageNumber(postil.pageIndex).short)").font(.footnote).foregroundStyle(.secondary)
                    }
                    PostilSummary(postil: postil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isOn && chat.postils.count >= ChatModel.mostPostils)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .scenarioControl("Attach: \(postil.title)", selected: isOn, action: toggle)
    }
}

/// A question to send with one tap.
private struct Suggestion: Identifiable {
    let label: String
    let message: String
    var id: String { label }

    static let page = [Suggestion(label: "Explain", message: "Explain this page."),
                       Suggestion(label: "Example", message: "Show me a worked example of what's on this page."),
                       Suggestion(label: "Quiz Me", message: "Quiz me on this page, one question at a time.")]
    static let postil = [Suggestion(label: "Check This", message: "Is what I wrote in this postil right?"),
                         Suggestion(label: "Explain", message: "Explain what this postil is about."),
                         Suggestion(label: "Make Cards", message: "Make flashcards from this postil.")]
    static let postils = [Suggestion(label: "Summarize", message: "Summarize my postils in this book."),
                          Suggestion(label: "Find Gaps", message: "Going by my postils, what am I still unsure about?"),
                          Suggestion(label: "Make Cards", message: "Make flashcards from my postils.")]
    static let part = [Suggestion(label: "Explain", message: "Explain this."),
                       Suggestion(label: "Why?", message: "Why is this true?"),
                       Suggestion(label: "Example", message: "Show me a worked example of this.")]
}

/// Everything about the next message, in one box.
private struct ChatComposer: View {
    @Bindable var chat: ChatModel
    let controller: PDFReaderController
    let workspace: WorkspaceModel

    private var page: BookPageNumber { controller.pageNumber(isBookVisible ? controller.currentPage : controller.postilEditor?.pageIndex ?? controller.currentPage) }
    private var isBookVisible: Bool { workspace.isVisible(.book) }
    /// The attached postils; one deleted meanwhile doesn't go.
    private var attached: [PostilContent] { chat.postils.compactMap { id in controller.postils.first { $0.id == id } } }
    @State private var isPicking = false
    private var selectedText: String? { isBookVisible && controller.tool == .select ? controller.selectedText : nil }
    /// Whether the open page has handwriting that could go along.
    private var hasWriting: Bool { !controller.ink(onPage: page.index).strokes.isEmpty }

    private var suggested: [Suggestion] {
        if isAboutPart { return Suggestion.part }
        if !attached.isEmpty { return Suggestion.postil }
        return !isBookVisible && !controller.postils.isEmpty ? Suggestion.postils : Suggestion.page
    }

    private var prompt: String {
        if isAboutPart { return "Ask about this" }
        if !attached.isEmpty { return attached.count == 1 ? "Ask about this postil" : "Ask about these postils" }
        return isBookVisible || controller.postils.isEmpty ? "Ask about this page" : "Ask about your postils"
    }

    @FocusState private var fieldIsFocused: Bool

    /// Something smaller than the page is being asked about.
    private var isAboutPart: Bool { chat.part != nil || selectedText != nil }
    private var showsSuggestions: Bool {
        !chat.isReplying && !chat.canTryAgain && chat.draft.isEmpty && (chat.entries.isEmpty || isAboutPart || !attached.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let deletion = chat.deletion { deletionRow(deletion.details) }
            if chat.problem != nil || chat.canTryAgain { problemRow }
            if showsSuggestions { suggestions }
            box
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .padding(.top, 4)
        // Something was just circled: type the question.
        .onAppear { if chat.part != nil { fieldIsFocused = true } }
        .onChange(of: chat.part) { if chat.part != nil { fieldIsFocused = true } }
        .onChange(of: fieldIsFocused) { _, isFocused in
            if isFocused { workspace.typing = .claude } else if workspace.typing == .claude { workspace.typing = nil }
        }
    }

    private func send() {
        guard chat.canSend else { return }
        chat.send()
        // The on-screen keyboard makes way for the answer.
        if GCKeyboard.coalesced == nil { fieldIsFocused = false }
    }

    /// Claude wants to delete something: nothing goes until the reader says so.
    private func deletionRow(_ details: ReaderToolbox.Deletion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(details.title).font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(details.items.prefix(4).enumerated()), id: \.offset) { Text($1).lineLimit(1) }
                if details.items.count > 4 { Text("and \(details.items.count - 4) more") }
            }
            .font(.subheadline)
            Text(details.warning).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Keep") { chat.answerDeletion(false) }
                    .buttonStyle(.bordered)
                    .scenarioControl("Keep From Claude") { chat.answerDeletion(false) }
                Button("Delete", role: .destructive) { chat.answerDeletion(true) }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .scenarioControl("Let Claude Delete") { chat.answerDeletion(true) }
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .contain)
    }

    private var problemRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            Text(chat.problem ?? "Claude hasn't answered this yet.")
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .scenarioControl("Chat Problem: \(chat.problem ?? "No reply yet.")") {}
            if chat.canTryAgain {
                Button("Try Again") { chat.tryAgain() }
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()
                    .frame(minHeight: 44)
                    .scenarioControl("Try Again") { chat.tryAgain() }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
    }

    private var suggestions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(suggested) { suggestion in
                    Button(suggestion.label) { ask(suggestion) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .font(.subheadline)
                        .accessibilityHint("Sends: \(suggestion.message)")
                        .scenarioControl("Suggestion: \(suggestion.label)") { ask(suggestion) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func ask(_ suggestion: Suggestion) {
        chat.draft = suggestion.message
        send()
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 0) {
            about.padding(.horizontal, 14).padding(.top, 12)
            if !attached.isEmpty { attachedPostils }
            TextField(prompt, text: $chat.draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($fieldIsFocused)
                .accessibilityLabel("Message to Claude")
                // A keyboard's Return sends, Shift-Return starts a line, as in Messages.
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard GCKeyboard.coalesced != nil, !press.modifiers.contains(.shift) else { return .ignored }
                    send()
                    return .handled
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .scenarioTextField("Ask Claude", text: $chat.draft)
            HStack(spacing: 4) {
                if !controller.postils.isEmpty { attachButton }
                modelMenu
                if hasWriting || chat.includesWriting { writingToggle }
                Spacer(minLength: 0)
                sendButton
            }
            .padding(.leading, controller.postils.isEmpty ? 14 : 4)
            .padding(.trailing, 4)
            .padding(.bottom, 4)
        }
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
        .contentShape(.rect(cornerRadius: 22))
        .onTapGesture { fieldIsFocused = true }
    }

    /// What the message is about: the circled part, the selection, or the page.
    @ViewBuilder
    private var about: some View {
        if let part = chat.part {
            HStack(spacing: 10) {
                if let preview = part.preview.flatMap(UIImage.init(data:)) {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 140, maxHeight: 64)
                        .background(.white)
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).stroke(Color(PDFReaderController.askColor).opacity(0.6)) }
                        .accessibilityLabel("The part you're asking about")
                }
                Text("Part of page \(part.page.short)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .scenarioControl("Chat Part: page \(part.page.short)") {}
                Spacer(minLength: 0)
                Button("Remove", systemImage: "xmark.circle.fill") { chat.part = nil }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .padding(.trailing, -12)
                    .scenarioControl("Remove Chat Part") { chat.part = nil }
            }
        } else {
            Label {
                Text(selectedText.map { "\u{201C}\($0)\u{201D}" } ?? "Page \(page.short)").lineLimit(1)
            } icon: {
                Image(systemName: selectedText == nil ? "doc.text" : "text.quote")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityLabel(selectedText.map { "Asking about the selected text: \($0)" } ?? "Claude can see page \(page.short)")
            .scenarioControl("Chat Page: \(page.short)") {}
        }
    }

    /// The postils that go with the message, each with a button to take it off.
    private var attachedPostils: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(attached) { postil in
                    let page = controller.pageNumber(postil.pageIndex).short, words = CardText.summary(postil.text)
                    HStack(spacing: 0) {
                        Label(words.isEmpty ? "Postil, p. \(page)" : "p. \(page): \(words)", systemImage: "note.text")
                            .font(.footnote)
                            .lineLimit(1)
                            .frame(maxWidth: 200, alignment: .leading)
                            .fixedSize()
                            .accessibilityLabel("Attached postil, page \(page). \(words)")
                        Button("Remove Postil", systemImage: "xmark.circle.fill") { chat.detach(postil: postil.id) }
                            .labelStyle(.iconOnly)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                            .frame(width: 40, height: 44)
                            .contentShape(.rect)
                            .scenarioControl("Remove Chat Postil: \(postil.title)") { chat.detach(postil: postil.id) }
                    }
                    .padding(.leading, 12)
                    .background(Color(PDFReaderController.postilColor).opacity(0.15), in: .capsule.inset(by: 5))
                }
            }
            .padding(.horizontal, 14)
        }
        .scrollIndicators(.hidden)
    }

    private var attachButton: some View {
        Button("Attach Postils", systemImage: "paperclip") { isPicking = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .hoverEffect()
            .disabled(chat.isReplying)
            .popover(isPresented: $isPicking) {
                PostilPicker(chat: chat, controller: controller, page: page.index).frame(minWidth: 320, minHeight: 360)
            }
            .scenarioControl("Attach Postils", enabled: !chat.isReplying) { isPicking = true }
    }

    private var modelMenu: some View {
        Menu {
            ForEach(ClaudeModel.allCases) { model in
                Toggle(isOn: Binding(get: { chat.model == model }, set: { _ in chat.model = model })) {
                    Text(model.title)
                    Text(model.summary)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(chat.model.title)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.footnote.weight(.medium))
            .fixedSize()
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(chat.isReplying)
        .accessibilityLabel("Model")
        .accessibilityValue(chat.model.title)
    }

    private var writingToggle: some View {
        Toggle(isOn: $chat.includesWriting) {
            Label("My Writing", systemImage: chat.includesWriting ? "checkmark" : "pencil.tip")
                .font(.footnote.weight(.medium))
                .lineLimit(1)
        }
        .toggleStyle(.button)
        .buttonBorderShape(.capsule)
        .disabled(chat.isReplying)
        .frame(minHeight: 44)
        .padding(.leading, 6)
        .accessibilityHint("Whether Claude sees your handwriting on the page")
        .scenarioControl("Include Writing in Chat", selected: chat.includesWriting) { chat.includesWriting.toggle() }
    }

    @ViewBuilder
    private var sendButton: some View {
        if chat.isReplying {
            Button("Stop", systemImage: "stop.fill") { chat.stop() }
                .buttonStyle(RoundButtonStyle(fill: .primary))
                .keyboardShortcut(.escape, modifiers: [])
                .scenarioControl("Stop Reply") { chat.stop() }
        } else {
            Button("Send", systemImage: "arrow.up", action: send)
                .buttonStyle(RoundButtonStyle(fill: .accentColor))
                .disabled(!chat.canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .scenarioControl("Send to Claude", enabled: chat.canSend, action: send)
        }
    }
}

/// The box's main action: a filled circle in a full-size target.
private struct RoundButtonStyle: ButtonStyle {
    let fill: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(isEnabled ? Color(.systemBackground) : Color(.tertiaryLabel))
            .frame(width: 34, height: 34)
            .background(isEnabled ? fill : Color(.tertiarySystemFill), in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

// MARK: - Transcript

/// The messages, typeset in one web page (see `ChatScript`).
private struct ChatTranscript: View {
    let chat: ChatModel
    @State private var page: WebPage?

    private struct Key: Equatable {
        var entries: [ChatModel.Entry]
        var page: ObjectIdentifier?
    }

    var body: some View {
        Group {
            if let page {
                WebView(page)
                    .webViewContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Messages fade out under the bar and the box instead of being cut off by a line.
        .overlay(alignment: .top) { edge(.top) }
        .overlay(alignment: .bottom) { edge(.bottom) }
        .task {
            if chat.page == nil {
                let taken = KaTeXPages.take()
                if !taken.isLoaded { _ = await KaTeXPages.load(taken.page) }
                _ = try? await taken.page.callJavaScript(ChatScript.source)
                chat.page = taken.page
            }
            page = chat.page
        }
        .task(id: Key(entries: chat.entries, page: page.map(ObjectIdentifier.init))) {
            guard let page, let json = try? JSONEncoder().encode(chat.entries) else { return }
            // Each picture goes over once, not with every piece of a reply.
            for entry in chat.entries where entry.hasPicture && !chat.picturesShown.contains(entry.id) {
                guard let picture = chat.picture(of: entry.id) else { continue }
                _ = try? await page.callJavaScript("addChatPicture(id, url)", arguments: [
                    "id": entry.id, "url": "data:image/jpeg;base64,\(picture.base64EncodedString())"])
                chat.picturesShown.insert(entry.id)
            }
            _ = try? await page.callJavaScript("showChat(json)", arguments: ["json": String(decoding: json, as: UTF8.self)])
        }
    }

    private func edge(_ edge: VerticalEdge) -> some View {
        LinearGradient(colors: [Color(.systemBackground), Color(.systemBackground).opacity(0)],
                       startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: 14)
            .allowsHitTesting(false)
    }
}
