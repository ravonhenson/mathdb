import SwiftUI

/// Connecting the user's own Claude account: what it needs, what it costs, and what's sent.
struct ClaudeConnectFields: View {
    /// In the panel it has its own box and a prominent button; in Settings, plain rows.
    var isInPanel = false
    static let console = URL(string: "https://platform.claude.com/keys/api-keys")!

    @State private var key = ""
    @State private var isChecking = false
    @State private var problem: String?

    private var canConnect: Bool { !isChecking && !key.allSatisfy(\.isWhitespace) }

    var body: some View {
        if isInPanel {
            field
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
            button.buttonStyle(.borderedProminent).controlSize(.large)
            problemText.font(.subheadline)
        } else {
            field
            button
            problemText
            Link("Get a Key from the Claude Console", destination: Self.console)
        }
    }

    private var field: some View {
        SecureField("API Key", text: $key)
            .textContentType(.password)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onSubmit(connect)
            .scenarioTextField("Claude API Key", text: $key)
    }

    private var button: some View {
        Button(action: connect) {
            HStack {
                Text(isChecking ? "Checking" : "Connect")
                if isChecking { ProgressView() }
            }
            .frame(maxWidth: isInPanel ? .infinity : nil)
        }
        .disabled(!canConnect)
        .scenarioControl("Connect Claude", enabled: canConnect, action: connect)
    }

    @ViewBuilder
    private var problemText: some View {
        if let problem {
            Text(problem).foregroundStyle(.red).scenarioControl("Connect Problem: \(problem)") {}
        }
    }

    private func connect() {
        guard canConnect else { return }
        problem = nil
        isChecking = true
        Task {
            do {
                try await ClaudeAccount.shared.connect(key)
                key = ""
            } catch {
                problem = error.localizedDescription
            }
            isChecking = false
        }
    }
}

struct ClaudeConnectFooter: View {
    var body: some View {
        Text("""
            When you send a message, the page you have open (its picture and text), what you've circled or selected, and the conversation \
            go to Anthropic. Your handwriting stays out unless you include it.

            Use is billed to your Claude Console account. Max, Ultra and Team plans include monthly API credits you can claim \
            on claude.ai. The key is kept only in this iPad's Keychain.
            """)
    }
}

/// In the panel, before there's a key: two steps and one main button.
struct ClaudeConnectView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect Claude").font(.title2.bold())
                    Text("Ask about the page you're reading, with your own Claude account.").foregroundStyle(.secondary)
                }
                step(1, "Get an API key") {
                    Link(destination: ClaudeConnectFields.console) {
                        Label("Open Claude Console", systemImage: "arrow.up.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                step(2, "Paste it here") { ClaudeConnectFields(isInPanel: true) }
                Divider()
                ClaudeConnectFooter().font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func step(_ number: Int, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(number). \(title)").font(.headline)
            content()
        }
    }
}

/// In Settings.
struct ClaudeSettingsSection: View {
    @State private var account = ClaudeAccount.shared

    var body: some View {
        Section {
            if account.isConnected {
                LabeledContent("Account", value: "Connected")
                Button("Disconnect", role: .destructive) { account.disconnect() }
                    .scenarioControl("Disconnect Claude") { account.disconnect() }
            } else {
                ClaudeConnectFields()
            }
        } header: {
            Text("Claude")
        } footer: {
            ClaudeConnectFooter()
        }
    }
}
