import Foundation
import Combine

enum TransferPhase: String {
    case idle = "Not transferred", uploading = "Buffering and verifying"
    case armed = "Buffered — waiting for your Start action"
    case starting = "Starting once — waiting for acknowledgement"
    case typing = "Typing", pausing = "Pausing", paused = "Paused"
    case resuming = "Resuming once — waiting for acknowledgement"
    case complete = "HID reports submitted — verify inserted text"
    case stopped = "Stopped — partial text may remain"

    var isActive: Bool {
        [.uploading, .armed, .starting, .typing, .pausing, .paused, .resuming].contains(self)
    }
}

@MainActor
final class ClientModel: ObservableObject {
    let transport = BLETransport()
    @Published var relayOrigin = ""
    @Published var prompt = ""
    @Published var provider = AIProvider.claude {
        didSet { if provider != oldValue { invalidateApproval() } }
    }
    @Published var language = "auto" {
        didSet { if language != oldValue { invalidateApproval() } }
    }
    @Published private(set) var blocks: [CodeBlock] = []
    @Published private(set) var selectedBlockID: UUID?
    @Published var preview = "" {
        didSet { if preview != oldValue { invalidateApproval() } }
    }
    @Published var reviewedSetup = false {
        didSet { if !reviewedSetup && oldValue { invalidateApproval() } }
    }
    @Published var resumeConsent = false
    @Published private(set) var approval: ApprovedCode?
    @Published private(set) var phase = TransferPhase.idle
    @Published private(set) var isGenerating = false
    @Published private(set) var isBusy = false
    @Published private(set) var isMockPreview = false
    @Published private(set) var sentBytes = 0
    @Published private(set) var typedBytes = 0
    @Published private(set) var totalBytes = 0
    @Published private(set) var message = "Review generated code, approve exact bytes, then buffer it. Typing requires a separate Start action and the board's physical confirmation."
    @Published private(set) var modelName = ""

    private var generationTask: Task<Void, Never>?
    private var operationTask: Task<Void, Never>?
    private var operationID: UUID?
    private var keepaliveTask: Task<Void, Never>?
    private var armedTimeoutTask: Task<Void, Never>?
    private var transferID: UInt32?
    private var chunkCount: UInt16 = 0
    private var startAttempted = false
    private var usedTransferIDs: Set<UInt32> = []

    init() {
        transport.onStop = { [weak self] reason in self?.transportStopped(reason) }
        transport.onComplete = { [weak self] ack in self?.receiveComplete(ack) }
    }

    var validationMessage: String? {
        do { _ = try ApprovedCode.validate(preview); return nil }
        catch { return error.localizedDescription }
    }

    var canApprove: Bool {
        !isGenerating && !isBusy && !phase.isActive && selectedBlockID != nil
        && reviewedSetup && !isMockPreview && validationMessage == nil
    }

    var canBuffer: Bool {
        transport.isReady && !transport.hasPendingExchange && !isGenerating && !isBusy && !phase.isActive && !isMockPreview
        && reviewedSetup && approval?.matches(preview) == true
    }

    private func invalidateApproval() {
        approval = nil
        if reviewedSetup { reviewedSetup = false }
        resumeConsent = false
        if phase.isActive { stop(reason: "Code or selection changed. Approval invalidated and transfer stopped.") }
    }

    func selectBlock(_ id: UUID) {
        guard let block = blocks.first(where: { $0.id == id }) else { return }
        invalidateApproval()
        selectedBlockID = id
        preview = block.code
    }

    func loadMockPreview() {
        guard !isGenerating, !phase.isActive else { return }
        invalidateApproval()
        isMockPreview = true
        blocks = [CodeBlock(language: "python", code: "def greet(name):\n\treturn f\"Hello, {name}!\"\n")]
        selectedBlockID = blocks.first?.id
        preview = blocks.first?.code ?? ""
        phase = .idle
        modelName = "Offline sample — no API call"
        message = "MOCK PREVIEW ONLY. This sample cannot be approved or transmitted. Use Generate with your HTTPS relay for a real request."
    }

    func generate() {
        guard !isGenerating, !phase.isActive else { return }
        invalidateApproval()
        let origin = relayOrigin
        let selectedProvider = provider
        let selectedLanguage = language
        let question = prompt
        isGenerating = true
        message = "Requesting code blocks from your configured relay…"
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isGenerating = false; self.generationTask = nil }
            do {
                let result = try await RelayClient().generate(baseURL: origin, provider: selectedProvider,
                                                             prompt: question, language: selectedLanguage)
                try Task.checkCancellation()
                guard self.provider == selectedProvider, self.language == selectedLanguage else {
                    throw ClientError.invalid("Provider/language changed. Generate again for the selected settings.")
                }
                try self.acceptGeneratedResponse(result)
            } catch is CancellationError {
                self.message = "Generation cancelled. No code was approved or transmitted."
            } catch {
                self.message = error.localizedDescription
            }
        }
    }

    func cancelGeneration() {
        generationTask?.cancel()
        invalidateApproval()
    }

    // This is the same response consumer used by the real relay path; it performs
    // no network/Bluetooth work and keeps server demo results preview-only.
    func acceptGeneratedResponse(_ result: GenerationResponse) throws {
        guard !phase.isActive, result.provider == provider, !result.blocks.isEmpty else {
            throw ClientError.invalid("Response no longer matches the current request.")
        }
        invalidateApproval()
        isMockPreview = result.demo == true
        blocks = result.blocks
        selectedBlockID = result.blocks.first?.id
        preview = result.blocks.first?.code ?? ""
        modelName = "\(result.provider.title) / \(result.model)\(isMockPreview ? " — DEMO preview only" : "")"
        phase = .idle
        message = isMockPreview
            ? "DEMO relay response: synthetic preview only. Approval and transmission are disabled. Configure a live approved relay for real generation."
            : "Only code blocks are shown. Select one, edit the exact preview and verify the editor setup before approval."
    }

    func approve() {
        guard canApprove else { return }
        do {
            approval = try ApprovedCode(code: preview)
            message = "Approved exact preview hash. Buffering does not type; Start remains a separate action."
        } catch { message = error.localizedDescription }
    }

    func bufferApprovedCode() {
        guard canBuffer, let approved = approval else { return }
        var id = UInt32.random(in: 1...UInt32.max)
        while usedTransferIDs.contains(id) { id = UInt32.random(in: 1...UInt32.max) }
        usedTransferIDs.insert(id)
        transferID = id
        startAttempted = false
        totalBytes = approved.bytes.count
        typedBytes = 0
        sentBytes = 0
        chunkCount = UInt16((approved.bytes.count + 127) / 128)
        phase = .uploading
        runOperation { model in
            var prepare = Data()
            prepare.appendLE(UInt32(approved.bytes.count))
            prepare.append(approved.digest)
            let ack = try await model.transport.exchange(
                BLEFrame(opcode: .prepare, transferID: id, payload: prepare),
                states: [.prepared], nextSequence: 0)
            try model.requireNoTyping(ack)
            for index in 0..<Int(model.chunkCount) {
                try Task.checkCancellation()
                try model.requireCurrentApproval(approved)
                let offset = index * 128
                let payload = Data(approved.bytes[offset..<min(offset + 128, approved.bytes.count)])
                let ack = try await model.transport.exchange(
                    BLEFrame(opcode: .chunk, transferID: id, sequence: UInt16(index), payload: payload),
                    states: [.prepared], nextSequence: UInt16(index + 1))
                try model.requireNoTyping(ack)
                model.sentBytes = offset + payload.count
            }
            try model.requireCurrentApproval(approved)
            let armed = try await model.transport.exchange(BLEFrame(opcode: .arm, transferID: id),
                                                           states: [.armed], nextSequence: model.chunkCount)
            try model.requireNoTyping(armed)
            model.phase = .armed
            model.armedTimeoutTask = Task { [weak model] in
                do { try await Task.sleep(for: .seconds(14)) } catch { return }
                guard let model, model.phase == .armed else { return }
                model.stop(reason: "Start confirmation window expired. Disconnected; review and approve again.")
            }
            model.message = "Buffered and hash verified. Check the cursor, press the board's physical confirmation button, then tap Start once within 5 seconds. Overall armed idle limit is 15 seconds. No automatic retry."
        }
    }

    func start() {
        guard phase == .armed, !isBusy, let approved = approval, let id = transferID,
              reviewedSetup, approved.matches(preview) else { return }
        // Approval is checked again immediately before the only START attempt.
        armedTimeoutTask?.cancel()
        armedTimeoutTask = nil
        phase = .starting
        startAttempted = true
        runOperation { model in
            try model.requireCurrentApproval(approved)
            let ack = try await model.transport.exchange(
                BLEFrame(opcode: .start, transferID: id, payload: Data([1])),
                states: [.typing, .complete], nextSequence: model.chunkCount)
            try model.updateProgress(ack)
            if model.phase != .complete {
                if ack.state == .complete { try model.finishWithTypedCount(ack.typed) }
                else { model.phase = .typing; model.startKeepalive() }
            }
        }
    }

    func pause() {
        guard phase == .typing, !isBusy, let id = transferID else { return }
        phase = .pausing
        runOperation { model in
            try await model.waitForLinkIdle()
            if model.phase == .complete { return }
            let ack = try await model.transport.exchange(BLEFrame(opcode: .pause, transferID: id),
                                                         states: [.paused, .complete], nextSequence: model.chunkCount)
            try model.updateProgress(ack)
            if model.phase == .complete { return }
            if ack.state == .complete { try model.finishWithTypedCount(ack.typed) }
            else {
                model.phase = .paused
                model.resumeConsent = false
                model.message = "Paused. Verify the cursor and partial text. Renew consent, press a fresh physical confirmation, then tap Resume once within 5 seconds."
            }
        }
    }

    func resume() {
        guard phase == .paused, !isBusy, resumeConsent, reviewedSetup,
              let approved = approval, approved.matches(preview), let id = transferID else { return }
        resumeConsent = false
        phase = .resuming
        runOperation { model in
            try await model.waitForLinkIdle()
            try model.requireCurrentApproval(approved)
            let ack = try await model.transport.exchange(
                BLEFrame(opcode: .resume, transferID: id, payload: Data([1])),
                states: [.typing, .complete], nextSequence: model.chunkCount)
            try model.updateProgress(ack)
            if model.phase != .complete {
                if ack.state == .complete { try model.finishWithTypedCount(ack.typed) }
                else { model.phase = .typing }
            }
        }
    }

    // ABORT is used only when no other frame is in flight. In all cases disconnect
    // invalidates approval and invokes the receiver's mandatory release/watchdog path.
    func abort() {
        guard phase.isActive, let id = transferID, transport.isReady,
              !transport.hasPendingExchange, !isBusy else {
            stop(reason: "Stopped and disconnected. Check any partial text; nothing will be replayed.")
            return
        }
        keepaliveTask?.cancel()
        keepaliveTask = nil
        phase = .stopped
        approval = nil
        reviewedSetup = false
        resumeConsent = false
        runOperation { model in
            _ = try await model.transport.exchange(BLEFrame(opcode: .abort, transferID: id),
                                                   states: [.aborted], nextSequence: nil)
            model.stop(reason: "Abort acknowledged; disconnected and approval invalidated.")
        }
    }

    func stop(reason: String) {
        operationTask?.cancel()
        keepaliveTask?.cancel()
        armedTimeoutTask?.cancel()
        transport.disconnect(reason: reason)
    }

    func becameInactive() {
        generationTask?.cancel()
        stop(reason: "App left the foreground. Receiver must stop and release all keys; approval invalidated.")
    }

    private func transportStopped(_ reason: String) {
        operationTask?.cancel()
        operationTask = nil
        operationID = nil
        keepaliveTask?.cancel()
        keepaliveTask = nil
        armedTimeoutTask?.cancel()
        armedTimeoutTask = nil
        // Change phase first so reviewedSetup's observer cannot re-enter stop().
        if phase.isActive { phase = .stopped }
        approval = nil
        reviewedSetup = false
        resumeConsent = false
        startAttempted = false
        transferID = nil
        isBusy = false
        message = reason
    }

    private func runOperation(_ operation: @escaping @MainActor (ClientModel) async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        let id = UUID()
        operationID = id
        operationTask = Task { [weak self] in
            guard let self else { return }
            do { try await operation(self); try Task.checkCancellation() }
            catch {
                if self.operationID == id { self.stop(reason: error.localizedDescription) }
            }
            if self.operationID == id {
                self.isBusy = false
                self.operationTask = nil
                self.operationID = nil
            }
        }
    }

    private func waitForLinkIdle() async throws {
        for _ in 0..<110 {
            try Task.checkCancellation()
            if !transport.hasPendingExchange { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ClientError.invalid("Could not serialize receiver commands. Transfer stopped.")
    }

    private func requireCurrentApproval(_ approved: ApprovedCode) throws {
        try Task.checkCancellation()
        guard reviewedSetup, approval?.digest == approved.digest, approved.matches(preview) else {
            throw ClientError.invalid("Exact-preview approval is no longer valid.")
        }
    }

    private func requireNoTyping(_ ack: Acknowledgement) throws {
        guard ack.typed == 0 else { throw ClientError.invalid("Receiver typed before Start; transfer stopped.") }
    }

    private func updateProgress(_ ack: Acknowledgement) throws {
        guard ack.typed >= UInt32(typedBytes), ack.typed <= UInt32(totalBytes) else {
            throw ClientError.invalid("Receiver reported an invalid typing count.")
        }
        typedBytes = Int(ack.typed)
    }

    private func finishWithTypedCount(_ typed: UInt32) throws {
        guard typed == UInt32(totalBytes) else { throw ClientError.invalid("Completion length does not match approved code.") }
        typedBytes = Int(typed)
        phase = .complete
        // Let a pending HELLO finish: cancelling it here could disconnect while
        // its legitimate ACK is still in flight. The loop exits on .complete.
        approval = nil
        reviewedSetup = false
        resumeConsent = false
        message = "Receiver submitted all HID reports. Compare the inserted code yourself; this does not prove the IDE received it correctly. Any new transfer needs a fresh approval."
    }

    private func receiveComplete(_ ack: Acknowledgement) {
        do {
            guard let transferID, startAttempted, phase.isActive,
                  ack.frame.transferID == transferID, ack.frame.sequence == 0,
                  ack.nextSequence == chunkCount else {
                throw ClientError.invalid("Unexpected or stale completion. Disconnected without replay.")
            }
            try updateProgress(ack)
            try finishWithTypedCount(ack.typed)
        } catch { stop(reason: error.localizedDescription) }
    }

    private func startKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                guard let self else { return }
                guard self.phase.isActive else { return }
                guard [.typing, .paused].contains(self.phase), !self.isBusy,
                      !self.transport.hasPendingExchange else { continue }
                do {
                    let ack = try await self.transport.exchange(BLEFrame(opcode: .hello),
                        states: [.typing, .paused, .complete], nextSequence: self.chunkCount)
                    try self.updateProgress(ack)
                    if self.phase == .complete { return }
                    if ack.state == .complete { try self.finishWithTypedCount(ack.typed); return }
                    self.phase = ack.state == .paused ? .paused : .typing
                    if ack.state == .paused {
                        self.resumeConsent = false
                        self.message = "Receiver paused, possibly because a human pressed a key. Check partial text before renewed consent and physical confirmation."
                    }
                } catch {
                    if self.phase != .complete { self.stop(reason: error.localizedDescription) }
                    return
                }
            }
        }
    }
}
