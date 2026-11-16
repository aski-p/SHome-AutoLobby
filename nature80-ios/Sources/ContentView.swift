import SwiftUI

struct ContentView: View {
    @ObservedObject var model: ClientModel
    @ObservedObject var transport: BLETransport
    @State private var relayToken = ""
    @State private var tokenMessage = ""

    private let languages = ["auto", "python", "typescript", "java", "swift", "javascript", "c", "cpp", "rust", "go"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Experimental dev-board client")
                        .font(.headline)
                    Text("Stock Nature80 support is unverified. This app connects only to the new custom BLE service. Use personal equipment and approved data.")
                        .font(.footnote)
                    Label("No automatic typing", systemImage: "hand.raised.fill")
                        .foregroundStyle(.orange)
                }
                relaySection
                receiverSection
                generationSection
                previewSection
                transferSection
                Section("Status") {
                    Text(model.message).font(.callout).textSelection(.enabled)
                }
            }
            .navigationTitle("Code to keyboard")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("STOP", role: .destructive) { model.abort() }
                        .accessibilityHint("Aborts or disconnects immediately; invalidates approval. Partial text is never replayed.")
                }
            }
        }
    }

    private var relaySection: some View {
        Section("1. Approved HTTPS relay") {
            TextField("https://relay.example.org", text: $model.relayOrigin)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(model.isGenerating || model.phase.isActive)
            SecureField("Relay access token — not a provider API key", text: $relayToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Button("Save token") {
                    do {
                        let endpoint = try RelayClient.endpoint(model.relayOrigin)
                        try RelayTokenStore.save(relayToken, for: endpoint)
                        relayToken = ""
                        tokenMessage = "Saved in device-only Keychain for this HTTPS origin."
                    } catch { tokenMessage = error.localizedDescription }
                }
                .disabled(model.phase.isActive || relayToken.isEmpty)
                Spacer()
                Button("Delete token", role: .destructive) {
                    do {
                        try RelayTokenStore.delete(for: RelayClient.endpoint(model.relayOrigin))
                        relayToken = ""
                        tokenMessage = "Token removed from Keychain."
                    } catch { tokenMessage = error.localizedDescription }
                }.disabled(model.phase.isActive)
            }
            if !tokenMessage.isEmpty { Text(tokenMessage).font(.footnote) }
            Text("Claude/OpenAI provider API keys stay on your relay. Subscription login tokens are not supported. Prompts and code are kept in app memory; do not enter private work data or credentials.")
                .font(.footnote)
        }
    }

    private var receiverSection: some View {
        Section("2. Enrolled development board") {
            Text(transport.status).font(.callout)
            Text("Enable enrollment physically on your board and use its authenticated bonding flow. The receiver must reject unencrypted, unauthenticated or unenrolled peers. The app cannot verify a board's security implementation from its advertised name.")
                .font(.footnote)
            HStack {
                Button(transport.isScanning ? "Scanning…" : "Scan custom service") { transport.scan() }
                    .disabled(transport.isScanning || transport.isReady || model.phase.isActive)
                Spacer()
                Button("Disconnect", role: .destructive) {
                    model.stop(reason: "User disconnected. Approval invalidated; check any partial text.")
                }
            }
            if !transport.isReady {
                ForEach(transport.devices) { device in
                    Button {
                        transport.connect(id: device.id)
                    } label: {
                        VStack(alignment: .leading) {
                            Text("Connect \(device.name)")
                            Text(device.id.uuidString).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var generationSection: some View {
        Section("3. Generate code blocks") {
            Picker("Provider", selection: $model.provider) {
                ForEach(AIProvider.allCases) { provider in Text(provider.title).tag(provider) }
            }
            .pickerStyle(.segmented)
            .disabled(model.isGenerating || model.phase.isActive)
            Picker("Language", selection: $model.language) {
                ForEach(languages, id: \.self) { Text($0).tag($0) }
            }.disabled(model.isGenerating || model.phase.isActive)
            TextEditor(text: $model.prompt)
                .frame(minHeight: 100)
                .accessibilityLabel("Question for the configured AI relay")
                .disabled(model.isGenerating || model.phase.isActive)
            HStack {
                Button(model.isGenerating ? "Generating…" : "Generate") { model.generate() }
                    .disabled(model.isGenerating || model.phase.isActive || model.prompt.isEmpty)
                Spacer()
                if model.isGenerating {
                    Button("Cancel generation", role: .destructive) { model.cancelGeneration() }
                }
            }
            Button("Load offline sample — preview only") { model.loadMockPreview() }
                .disabled(model.isGenerating || model.phase.isActive)
            if !model.modelName.isEmpty { Text(model.modelName).font(.caption) }
        }
    }

    private var previewSection: some View {
        Section("4. Select, edit and approve exact code") {
            if model.isMockPreview {
                Label("DEMO / MOCK PREVIEW — transmission disabled", systemImage: "eye")
                    .font(.headline).foregroundStyle(.orange)
            }
            ForEach(Array(model.blocks.enumerated()), id: \.element.id) { index, block in
                Button {
                    model.selectBlock(block.id)
                } label: {
                    HStack {
                        Text("Block \(index + 1): \(block.language) · \(block.code.utf8.count) bytes")
                        Spacer()
                        if model.selectedBlockID == block.id { Image(systemName: "checkmark.circle.fill") }
                    }
                }.disabled(model.phase.isActive || model.isGenerating)
            }
            TextEditor(text: $model.preview)
                .font(.system(.body, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(minHeight: 240)
                .accessibilityLabel("Exact code preview for approval")
                .disabled(model.phase.isActive || model.isGenerating)
            Text("\(model.preview.utf8.count) / 16,384 UTF-8 bytes. Transfer accepts printable US ASCII plus LF and TAB only. Editing, provider or block changes invalidate approval.")
                .font(.footnote)
            if let validation = model.validationMessage {
                Text(validation).font(.footnote).foregroundStyle(.red)
            }
            Text("Before typing: choose English US / US ANSI input, turn the Hangul IME off and turn Caps Lock OFF. Place the cursor in your personal editor. Disable auto brackets, auto-indent and automatic formatting. Check the inserted text afterwards. Human key activity must pause the receiver.")
                .font(.callout)
            Toggle("I reviewed this code and checked the cursor, input language, Caps Lock OFF and editor settings", isOn: $model.reviewedSetup)
                .disabled(model.phase.isActive || model.isGenerating || model.isMockPreview)
            Button("Approve this exact preview") { model.approve() }
                .disabled(!model.canApprove)
            if let approval = model.approval {
                Text("Approved SHA-256: \(approval.shortHash)")
                    .font(.caption2.monospaced()).textSelection(.enabled)
            }
        }
    }

    private var transferSection: some View {
        Section("5. Buffer, confirm and type") {
            Text(model.phase.rawValue).font(.headline)
            ProgressView("Buffered: \(model.sentBytes) / \(model.totalBytes) bytes",
                         value: Double(model.sentBytes), total: Double(max(1, model.totalBytes)))
            ProgressView("HID submitted: \(model.typedBytes) / \(model.totalBytes) bytes",
                         value: Double(model.typedBytes), total: Double(max(1, model.totalBytes)))
            Button("Buffer approved code — no typing yet") { model.bufferApprovedCode() }
                .disabled(!model.canBuffer)
            if model.phase == .armed || model.phase == .starting {
                Text("Press the development board's physical confirmation button, then tap Start once within 5 seconds. START is never retried. The armed session expires after 15 seconds of idle time.")
                    .font(.callout).foregroundStyle(.orange)
                Button("Start typing once") { model.start() }
                    .disabled(model.phase != .armed || model.isBusy)
            }
            if model.phase == .typing || model.phase == .pausing {
                Button("Pause typing") { model.pause() }
                    .disabled(model.phase != .typing || model.isBusy)
            }
            if model.phase == .paused || model.phase == .resuming {
                Text("Check partial text and the cursor. Press a fresh physical confirmation, then tap Resume within 5 seconds. Characters already submitted will not be replayed.")
                    .font(.callout)
                Toggle("I renew consent to resume the unchanged approved code", isOn: $model.resumeConsent)
                    .disabled(model.isBusy)
                Button("Resume once") { model.resume() }
                    .disabled(model.phase != .paused || !model.resumeConsent || model.isBusy)
            }
            Button("Abort / stop and disconnect", role: .destructive) { model.abort() }
            Text("Leaving the foreground, disconnecting, cancelling or any validation error stops the session and clears approval. On loss of radio the receiver must stop on disconnect or its 15-second watchdog. Do not automatically restart after an ambiguous response.")
                .font(.footnote)
        }
    }
}
