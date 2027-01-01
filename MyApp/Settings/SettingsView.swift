import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var sampleStatus: String?

    @AppStorage(AppSettings.Key.handwritingRetention)
    private var handwritingRetention = AppSettings.Default.handwritingRetention

    @AppStorage(HandwritingSamples.Key.enabled, store: HandwritingSamples.defaults)
    private var savesSamples = false
    @State private var isAskingConsent = false
    @State private var sampleCount = 0
    @State private var isConfirmingDeleteSamples = false
    @State private var exportedSamples: SamplesFile?
    @State private var sampleError: String?
    @State private var serverStatus: String?
    @State private var isCheckingServer = false

    /// The server that reads printed math circled on PDFs.
    private var mathServerSection: some View {
        Section {
            if let client = MathServerClient.configured {
                LabeledContent("Server", value: client.config.url.host() ?? client.config.url.absoluteString)
                Button {
                    Task { await checkServer(client) }
                } label: {
                    HStack {
                        Text("Test Connection")
                        if isCheckingServer { Spacer(); ProgressView() }
                    }
                }
                .disabled(isCheckingServer)
            } else {
                LabeledContent("Server", value: "Not Set Up")
            }
        } header: {
            Text("Reading Printed Math")
        } footer: {
            if let serverStatus {
                Text(serverStatus)
            } else {
                Text("Math circled on a PDF is sent as a picture to the math server and comes back as LaTeX. Only the circled part is sent, and it isn't kept.")
            }
        }
    }

    private func checkServer(_ client: MathServerClient) async {
        isCheckingServer = true
        defer { isCheckingServer = false }
        switch await client.checkReady() {
        case .success: serverStatus = "Connected. The server is ready."
        case .failure(let error): serverStatus = error.errorDescription
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Keep Handwriting", selection: $handwritingRetention) {
                        ForEach(HandwritingRetention.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } header: {
                    Text("Handwriting")
                } footer: {
                    Text("Your handwriting stays on this iPad, unless you include it in a conversation with Claude. Time, grade, and the recognized answer are always kept.")
                }

                samplesSection

                mathServerSection

                ClaudeSettingsSection()

                #if DEBUG
                Section {
                    Button("Add Sample Set") {
                        do {
                            try SampleData.insertCalculusSet(into: modelContext)
                            sampleStatus = "Added “Sample: Calculus Basics” to Sets."
                        } catch {
                            sampleStatus = "Couldn't add the sample set: \(error.localizedDescription)"
                        }
                    }
                } header: {
                    Text("Developer")
                } footer: {
                    if let sampleStatus { Text(sampleStatus) }
                }
                #endif

                Section("About") {
                    LabeledContent("Version", value: Self.appVersion)
                    NavigationLink("Acknowledgements") {
                        AcknowledgementsView()
                    }
                }
            }
            .navigationTitle("Settings")
            .onAppear { sampleCount = HandwritingSamples.count }
            .sheet(isPresented: $isAskingConsent) {
                SampleConsentView {
                    HandwritingSamples.defaults.set(Date.now.timeIntervalSince1970, forKey: HandwritingSamples.Key.consentedAt)
                    HandwritingSamples.defaults.set(HandwritingSamples.consentVersion, forKey: HandwritingSamples.Key.consentVersion)
                    savesSamples = true
                }
            }
            .sheet(item: $exportedSamples) { file in
                ShareSheet(url: file.url)
            }
            .confirmationDialog("Delete all handwriting samples?", isPresented: $isConfirmingDeleteSamples,
                                titleVisibility: .visible) {
                Button("Delete \(sampleCount) Samples", role: .destructive) { deleteSamples() }
            } message: {
                Text("This removes every saved sample from this iPad. It can't be undone.")
            }
            .alert("Couldn't Export", isPresented: Binding(get: { sampleError != nil },
                                                           set: { if !$0 { sampleError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(sampleError ?? "")
            }
        }
    }

    /// Turning samples on asks first; turning them off doesn't.
    private var samplesToggle: Binding<Bool> {
        Binding(get: { savesSamples }, set: { on in
            if on { isAskingConsent = true } else { savesSamples = false }
        })
    }

    private var samplesSection: some View {
        Section {
            Toggle("Save Handwriting Samples", isOn: samplesToggle)
                .scenarioControl("Save Handwriting Samples", selected: savesSamples) {
                    samplesToggle.wrappedValue = !savesSamples
                }
            if savesSamples || sampleCount > 0 {
                LabeledContent("Saved Samples", value: "\(sampleCount)")
                    .scenarioControl("Saved Samples: \(sampleCount)") {}
                Button("Export Samples…", systemImage: "square.and.arrow.up") { exportSamples() }
                    .disabled(sampleCount == 0)
                    .scenarioControl("Export Samples", enabled: sampleCount > 0) { exportSamples() }
                Button("Delete All Samples", systemImage: "trash", role: .destructive) {
                    isConfirmingDeleteSamples = true
                }
                .disabled(sampleCount == 0)
                .scenarioControl("Delete All Samples", enabled: sampleCount > 0) { deleteSamples() }
            }
        } header: {
            Text("Improve Handwriting Reading")
        } footer: {
            Text("Off unless you turn it on. When you fix or confirm how a line was read, or a study answer is checked correct, that line's handwriting and text are saved on this iPad. Nothing is sent anywhere; you can export or delete them.")
        }
    }

    private func exportSamples() {
        do {
            exportedSamples = SamplesFile(url: try HandwritingSamples.exportArchive())
        } catch {
            sampleError = error.localizedDescription
        }
    }

    private func deleteSamples() {
        HandwritingSamples.deleteAll()
        sampleCount = HandwritingSamples.count
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

private struct SamplesFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Explains what saving handwriting samples means before it's turned on.
struct SampleConsentView: View {
    let onAgree: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Samples of your handwriting, with what it really says, can train the reader to read your writing better.")
                        .font(.title3)
                    point("What's saved", "square.and.pencil",
                          "One line of handwriting and the text it says, when you fix or confirm how a line was read, or when a study answer you wrote is checked correct. Also what the app read and which version read it.")
                    point("What isn't", "eye.slash",
                          "Note titles, other lines, your cards, and anything about you or this iPad.")
                    point("Where it goes", "ipad",
                          "Only on this iPad, and not in iCloud backups. Nothing is uploaded. You can export the samples yourself.")
                    point("Your control", "hand.raised",
                          "Turn this off at any time to stop saving. Delete all samples at any time in Settings.")
                }
                .padding()
            }
            .navigationTitle("Save Handwriting Samples?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not Now") { dismiss() }
                        .scenarioControl("Not Now") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Samples") { agree() }
                        .scenarioControl("Agree to Save Samples") { agree() }
                }
            }
        }
    }

    private func agree() {
        onAgree()
        dismiss()
    }

    private func point(_ title: String, _ image: String, _ text: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: image).foregroundStyle(.tint)
        }
    }
}

#Preview {
    SettingsView()
}
