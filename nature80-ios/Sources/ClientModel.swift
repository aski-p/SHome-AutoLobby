import Foundation
import Combine

enum AIConnectionMode: String, CaseIterable, Identifiable {
    case subscription = "구독 OAuth", relay = "기존 API 서버"
    var id: String { rawValue }
}

enum TransferPhase: String {
    case idle = "전송 전", uploading = "코드 전송·검증 중"
    case armed = "코드 준비 완료 · 입력 시작을 기다리는 중"
    case starting = "입력 시작 요청 · 응답 대기 중"
    case typing = "입력 중", pausing = "일시 정지 요청 중", paused = "일시 정지됨"
    case resuming = "입력 재개 요청 · 응답 대기 중"
    case complete = "입력 전송 완료 · 편집기 내용을 직접 확인하세요"
    case stopped = "중단됨 · 일부 입력이 남아 있을 수 있습니다"

    var isActive: Bool {
        [.uploading, .armed, .starting, .typing, .pausing, .paused, .resuming].contains(self)
    }
}

@MainActor
final class ClientModel: ObservableObject {
    let transport = BLETransport()
    let auth: OpenAIAuthManager
    @Published var connectionMode = AIConnectionMode.subscription {
        didSet { if connectionMode != oldValue { cancelGeneration(); clearGeneratedContent() } }
    }
    @Published var relayOrigin = ""
    @Published var generationKind = GenerationKind.taskPlan {
        didSet { if generationKind != oldValue { cancelGeneration(); clearGeneratedContent() } }
    }
    @Published private(set) var taskPlan: TaskPlan?
    var selectedTaskStep: TaskPlan.Step? {
        guard let plan = taskPlan, let index = blocks.firstIndex(where: { $0.id == selectedBlockID }), plan.steps.indices.contains(index) else { return nil }
        return plan.steps[index]
    }
    var selectedStepWasEdited: Bool { selectedTaskStep.map { $0.text != preview } ?? false }
    @Published var prompt = ""
    @Published var provider = AIProvider.gpt {
        didSet { if provider != oldValue { cancelGeneration(); clearGeneratedContent() } }
    }
    @Published var language = "auto" {
        didSet { if language != oldValue { cancelGeneration(); clearGeneratedContent() } }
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
    @Published private(set) var generationStatus = "원하는 작업을 설명하고 계획 제안을 요청하세요."
    @Published private(set) var generationError: String?
    @Published private(set) var generationFailureID: UUID?
    @Published private(set) var isBusy = false
    @Published private(set) var isSceneActive = true
    @Published private(set) var isMockPreview = false
    @Published private(set) var sentBytes = 0
    @Published private(set) var typedBytes = 0
    @Published private(set) var totalBytes = 0
    @Published private(set) var message = "생성된 코드를 검토·승인한 뒤 장치로 보내세요. 실제 입력은 보드의 물리 확인과 별도의 입력 시작이 필요합니다."
    @Published private(set) var modelName = ""

    private var generationTask: Task<Void, Never>?
    private var generationCancellationReason = "코드 생성을 취소했습니다. 승인하거나 전송한 내용은 없습니다."
    private var operationTask: Task<Void, Never>?
    private var operationID: UUID?
    private var keepaliveTask: Task<Void, Never>?
    private var armedTimeoutTask: Task<Void, Never>?
    private var transferID: UInt32?
    private var chunkCount: UInt16 = 0
    private var startAttempted = false
    private var usedTransferIDs: Set<UInt32> = []

    init(auth: OpenAIAuthManager? = nil) {
        self.auth = auth ?? OpenAIAuthManager()
        transport.onStop = { [weak self] reason in self?.transportStopped(reason) }
        transport.onComplete = { [weak self] ack in self?.receiveComplete(ack) }
    }

    var validationMessage: String? {
        do { _ = try ApprovedCode.validate(preview); return nil }
        catch { return ClientError.userMessage(for: error) }
    }

    var generationBlockReason: String? {
        if !isSceneActive { return "앱 화면으로 돌아온 뒤 작업을 요청하세요." }
        if isGenerating { return "코드 생성이 진행 중입니다." }
        if phase.isActive { return "키보드 전송을 마치거나 중단한 뒤 생성하세요." }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "먼저 원하는 작업을 질문에 입력하세요." }
        if generationKind == .taskPlan && (connectionMode != .subscription || provider != .gpt) {
            return "작업 계획은 ChatGPT 구독 연결에서 지원합니다. 기존 API 서버는 코드 생성 모드를 선택하세요."
        }
        if connectionMode == .subscription {
            if provider != .gpt { return "구독 OAuth에서는 GPT를 선택하세요. Claude 구독 로그인은 제공하지 않습니다." }
            if auth.isBusy { return "ChatGPT 계정 연결 작업이 끝날 때까지 기다려 주세요." }
            if !auth.isConnected { return "ChatGPT 계정 연결을 먼저 완료하세요. 1번 영역의 계정 상태를 확인하세요." }
            if auth.isLoadingModels { return "사용 가능한 GPT 모델을 불러오고 있습니다…" }
            if auth.selectedModel.isEmpty || !auth.models.contains(where: { $0.slug == auth.selectedModel }) {
                return "사용할 GPT 모델이 아직 없습니다. 아래 ‘모델 불러오기’를 누르세요."
            }
        }
        return nil
    }

    var canGenerate: Bool { generationBlockReason == nil }

    var canApprove: Bool {
        isSceneActive && !isGenerating && !isBusy && !phase.isActive && selectedBlockID != nil
        && reviewedSetup && !isMockPreview && validationMessage == nil
    }

    var canBuffer: Bool {
        isSceneActive && transport.isReady && !transport.hasPendingExchange && !isGenerating && !isBusy && !phase.isActive && !isMockPreview
        && reviewedSetup && approval?.matches(preview) == true
    }

    private func invalidateApproval() {
        approval = nil
        if reviewedSetup { reviewedSetup = false }
        resumeConsent = false
        if phase.isActive { stop(reason: "코드나 선택이 바뀌어 승인을 취소하고 전송을 중단했습니다.") }
    }

    func selectBlock(_ id: UUID) {
        guard let block = blocks.first(where: { $0.id == id }) else { return }
        invalidateApproval()
        selectedBlockID = id
        preview = block.code
    }

    func loadMockPreview() {
        guard !isGenerating, !phase.isActive else { return }
        clearGeneratedContent()
        if generationKind == .taskPlan {
            let json = #"{"version":1,"summary":"예제 작업 계획: 인사 함수를 두 단계로 작성합니다. AI를 호출하지 않으며 키보드로 전송하지 않습니다.","steps":[{"id":"greet","title":"인사 함수 작성","preconditions":["빈 Python 편집기를 열었다고 가정합니다.","예제는 화면 확인용이며 실제 입력하지 않습니다."],"action":"type_text","text":"def greet(name):\n\treturn f\"Hello, {name}!\"\n"},{"id":"example","title":"호출 예제 작성","preconditions":["함수 아래에 커서가 있다고 가정합니다.","실제 작업에서는 편집기와 입력 위치를 직접 확인해야 합니다."],"action":"type_text","text":"greeting = greet(\"World\")\n"}]}"#
            do {
                let plan = try TaskPlanParser.parse([CodeBlock(language: "json", code: json)])
                applyParsedPlan(plan, demo: true, source: "예제 작업 계획 · AI 호출 없음")
            } catch {
                generationError = ClientError.userMessage(for: error)
                generationStatus = generationError ?? "예제를 열지 못했습니다."
                message = generationStatus
            }
            return
        }
        taskPlan = nil
        invalidateApproval()
        isMockPreview = true
        blocks = [CodeBlock(language: "python", code: "def greet(name):\n\treturn f\"Hello, {name}!\"\n")]
        selectedBlockID = blocks.first?.id
        preview = blocks.first?.code ?? ""
        phase = .idle
        modelName = "오프라인 예제 · AI 호출 없음"
        message = "예제 미리보기입니다. 승인하거나 키보드로 전송할 수 없습니다. 새 코드는 ChatGPT 로그인 또는 기존 API 서버 연결 후 생성하세요."
        generationError = nil
        generationStatus = message
    }

    func generate() {
        guard isSceneActive, !isGenerating, !phase.isActive else { return }
        clearGeneratedContent()
        if let reason = generationBlockReason {
            generationError = reason
            generationStatus = reason
            generationFailureID = UUID()
            message = reason
            return
        }
        let origin = relayOrigin
        let selectedProvider = provider
        let selectedLanguage = language
        let selectedMode = connectionMode
        let accountID = auth.selectedAccountID
        let selectedKind = generationKind
        let question = prompt
        generationError = nil
        generationCancellationReason = "코드 생성을 취소했습니다. 승인하거나 전송한 내용은 없습니다."
        isGenerating = true
        message = selectedKind == .taskPlan ? "ChatGPT에 작업 계획을 요청하고 있습니다…" : selectedMode == .subscription ? "ChatGPT 구독으로 코드 생성을 요청하고 있습니다…" : "서버에 코드 생성을 요청하고 있습니다…"
        generationStatus = message
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isGenerating = false; self.generationTask = nil }
            do {
                try Task.checkCancellation()
                let result: GenerationResponse
                if selectedMode == .subscription {
                    guard selectedProvider == .gpt else {
                        throw ClientError.invalid("Claude는 이 앱에서 구독 계정 OAuth 로그인을 지원하지 않습니다. 공식 정책 안내를 확인하세요.")
                    }
                    let accessToken = try await self.auth.accessTokenForGeneration()
                    let model = self.auth.selectedModel
                    guard !model.isEmpty else { throw ClientError.invalid("ChatGPT 계정의 모델을 먼저 불러와 선택하세요.") }
                    result = try await ChatGPTClient.generate(accessToken: accessToken, model: model,
                                                             prompt: question, language: selectedLanguage, kind: selectedKind)
                } else {
                    result = try await RelayClient().generate(baseURL: origin, provider: selectedProvider,
                                                              prompt: question, language: selectedLanguage)
                }
                try Task.checkCancellation()
                guard self.provider == selectedProvider, self.language == selectedLanguage,
                      self.connectionMode == selectedMode, self.generationKind == selectedKind else {
                    throw ClientError.invalid("AI나 언어 선택이 바뀌었습니다. 현재 설정으로 코드를 다시 생성하세요.")
                }
                if selectedMode == .subscription {
                    guard self.auth.selectedAccountID == accountID, self.auth.isConnected else {
                        throw ClientError.invalid("생성 중 ChatGPT 계정 연결이 바뀌었습니다. 새 계정으로 다시 요청하세요.")
                    }
                }
                if selectedKind == .taskPlan { try self.acceptGeneratedPlan(result) }
                else { try self.acceptGeneratedResponse(result) }
            } catch is CancellationError {
                self.message = self.generationCancellationReason
                self.generationStatus = self.message
            } catch {
                if Task.isCancelled {
                    self.message = self.generationCancellationReason
                    self.generationStatus = self.message
                } else {
                    self.message = ClientError.userMessage(for: error)
                    self.generationStatus = self.message
                    self.generationError = self.message
                    self.generationFailureID = UUID()
                }
            }
        }
    }

    func cancelGeneration(reason: String = "코드 생성을 취소했습니다. 승인하거나 전송한 내용은 없습니다.") {
        if isGenerating { generationCancellationReason = reason }
        generationTask?.cancel()
        invalidateApproval()
    }

    func authenticationChanged() {
        cancelGeneration()
        clearGeneratedContent()
    }

    // This is the same response consumer used by the real relay path; it performs
    // no network/Bluetooth work and keeps server demo results preview-only.
    func acceptGeneratedResponse(_ result: GenerationResponse) throws {
        guard !phase.isActive, result.provider == provider, !result.blocks.isEmpty else {
            throw ClientError.invalid("응답이 현재 요청과 일치하지 않습니다. 코드를 다시 생성하세요.")
        }
        invalidateApproval()
        isMockPreview = result.demo == true
        taskPlan = nil
        blocks = result.blocks
        selectedBlockID = result.blocks.first?.id
        preview = result.blocks.first?.code ?? ""
        modelName = "\(result.provider.title) / \(result.model)\(isMockPreview ? " · 예제 미리보기 전용" : "")"
        phase = .idle
        message = isMockPreview
            ? "서버가 반환한 예제 미리보기입니다. 승인과 전송을 사용할 수 없습니다. 새 코드를 생성하려면 실제 AI 서버를 설정하세요."
            : "코드 블록만 표시했습니다. 하나를 선택해 검토·수정하고 PC 편집기 설정을 확인한 뒤 승인하세요."
        generationError = nil
        generationStatus = message
    }

    private func clearGeneratedContent() {
        invalidateApproval()
        taskPlan = nil
        blocks = []
        selectedBlockID = nil
        preview = ""
    }

    func acceptGeneratedPlan(_ result: GenerationResponse) throws {
        guard !phase.isActive else { throw ClientError.invalid("현재 입력을 마치거나 중단하세요.") }
        clearGeneratedContent()
        guard generationKind == .taskPlan, connectionMode == .subscription, provider == .gpt, result.provider == provider else { throw ClientError.invalid("현재 AI 요청과 일치하지 않는 계획입니다.") }
        let plan = try TaskPlanParser.parse(result.blocks)
        applyParsedPlan(plan, demo: result.demo == true, source: "\(result.provider.title) / \(result.model)")
    }

    private func applyParsedPlan(_ plan: TaskPlan, demo: Bool, source: String) {
        taskPlan = plan
        blocks = plan.steps.map { CodeBlock(language: "text", code: $0.text) }
        selectedBlockID = blocks.first?.id
        preview = blocks.first?.code ?? ""
        isMockPreview = demo
        modelName = source
        phase = .idle
        generationError = nil
        generationStatus = demo
            ? "예제 작업 계획입니다. AI 호출·키보드 전송 없이 단계 선택과 편집을 체험하세요. 승인할 수 없습니다."
            : "GPT의 계획을 검토하고 한 단계씩 승인하세요. 다음 단계는 자동 실행하지 않습니다."
        message = generationStatus
    }

    func approve() {
        guard canApprove else { return }
        do {
            approval = try ApprovedCode(code: preview)
            message = "현재 코드의 전송을 승인했습니다. 장치로 보낸 뒤 입력 시작을 따로 눌러야 합니다."
        } catch { message = ClientError.userMessage(for: error) }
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
                model.stop(reason: "입력 시작 대기 시간이 지나 연결을 끊었습니다. 다시 검토하고 승인하세요.")
            }
            model.message = "코드 전송과 검증을 마쳤습니다. 커서를 확인하고 보드의 확인 버튼을 누른 뒤 5초 안에 입력 시작을 누르세요. 15초 동안 대기하면 중단되며 자동 재시도하지 않습니다."
        }
    }

    func start() {
        guard isSceneActive, phase == .armed, !isBusy, let approved = approval, let id = transferID,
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
                model.message = "일시 정지했습니다. 커서와 입력된 내용을 확인하고 재개에 동의하세요. 보드 확인 버튼을 다시 누른 뒤 5초 안에 입력 재개를 누르세요."
            }
        }
    }

    func resume() {
        guard isSceneActive, phase == .paused, !isBusy, resumeConsent, reviewedSetup,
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
            stop(reason: "중단하고 연결을 끊었습니다. 이미 입력된 내용을 확인하세요. 자동 재전송하지 않습니다.")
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
            model.stop(reason: "장치의 중단을 확인하고 연결과 승인을 취소했습니다.")
        }
    }

    func stop(reason: String) {
        operationTask?.cancel()
        keepaliveTask?.cancel()
        armedTimeoutTask?.cancel()
        transport.disconnect(reason: reason)
    }

    func sceneChanged(_ scene: ClientSceneState) {
        if scene == .active {
            isSceneActive = true
            transport.setSceneActive(true)
            return // Never reconnect, restore approval, or resume automatically.
        }
        // Decide from the original approval/work state, before clearing anything.
        let keepSetup = BLESetupPolicy.mayKeepConnection(scene: scene,
            connecting: transport.isPreparingConnection, ready: transport.isReady,
            pending: transport.pendingRequest, hasApproval: approval != nil || reviewedSetup || resumeConsent,
            hasTransfer: phase.isActive, busy: isBusy, generating: isGenerating,
            awaitingFirstScanAuthorization: transport.isAwaitingFirstScanAuthorization)
        isSceneActive = false
        transport.setSceneActive(false)
        if keepSetup {
            invalidateApproval()
            message = transport.isAwaitingFirstScanAuthorization
                ? "블루투스 권한을 확인하고 있습니다. 앱으로 돌아오면 장치를 검색합니다."
                : "연결 설정만 기다리고 있습니다. 앱 화면으로 돌아온 뒤 내용을 검토·승인하세요."
        } else {
            becameInactive()
        }
    }

    // Hard stop for disappearance/background and every non-setup interruption.
    func becameInactive() {
        isSceneActive = false
        transport.setSceneActive(false)
        if isGenerating {
            generationCancellationReason = "앱이 비활성화되어 코드 생성을 취소했습니다. 앱 화면을 열어 둔 상태에서 다시 생성하세요."
        }
        generationTask?.cancel()
        stop(reason: "앱을 벗어나 연결과 승인을 취소했습니다. 수신 장치는 입력을 멈추고 모든 키를 해제해야 합니다.")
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
                if self.operationID == id { self.stop(reason: ClientError.userMessage(for: error)) }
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
        throw ClientError.invalid("장치 요청의 처리 순서를 확인할 수 없어 전송을 중단했습니다.")
    }

    private func requireCurrentApproval(_ approved: ApprovedCode) throws {
        try Task.checkCancellation()
        guard reviewedSetup, approval?.digest == approved.digest, approved.matches(preview) else {
            throw ClientError.invalid("현재 코드의 승인이 유효하지 않습니다. 다시 확인하고 승인하세요.")
        }
    }

    private func requireNoTyping(_ ack: Acknowledgement) throws {
        guard ack.typed == 0 else { throw ClientError.invalid("입력 시작 전에 장치가 키 입력을 보고해 전송을 중단했습니다.") }
    }

    private func updateProgress(_ ack: Acknowledgement) throws {
        guard ack.typed >= UInt32(typedBytes), ack.typed <= UInt32(totalBytes) else {
            throw ClientError.invalid("장치가 올바르지 않은 입력 진행 상태를 보고했습니다.")
        }
        typedBytes = Int(ack.typed)
    }

    private func finishWithTypedCount(_ typed: UInt32) throws {
        guard typed == UInt32(totalBytes) else { throw ClientError.invalid("완료된 입력 길이가 승인한 코드와 다릅니다.") }
        typedBytes = Int(typed)
        phase = .complete
        // Let a pending HELLO finish: cancelling it here could disconnect while
        // its legitimate ACK is still in flight. The loop exits on .complete.
        approval = nil
        reviewedSetup = false
        resumeConsent = false
        message = "장치가 모든 키 입력 신호를 보냈습니다. 편집기 내용이 정확한지는 직접 비교하세요. 새 전송에는 다시 승인이 필요합니다."
    }

    private func receiveComplete(_ ack: Acknowledgement) {
        do {
            guard let transferID, startAttempted, phase.isActive,
                  ack.frame.transferID == transferID, ack.frame.sequence == 0,
                  ack.nextSequence == chunkCount else {
                throw ClientError.invalid("완료 응답을 확인할 수 없어 연결을 끊었습니다. 입력을 반복하지 않습니다.")
            }
            try updateProgress(ack)
            try finishWithTypedCount(ack.typed)
        } catch { stop(reason: ClientError.userMessage(for: error)) }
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
                        self.message = "장치가 일시 정지했습니다. 사람이 키를 눌렀을 수 있습니다. 입력된 내용을 확인한 뒤 다시 동의하고 물리 확인을 진행하세요."
                    }
                } catch {
                    if self.phase != .complete { self.stop(reason: ClientError.userMessage(for: error)) }
                    return
                }
            }
        }
    }
}
