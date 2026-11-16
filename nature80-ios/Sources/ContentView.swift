import SwiftUI

struct ContentView: View {
    @ObservedObject var model: ClientModel
    @ObservedObject var transport: BLETransport
    @ObservedObject var auth: OpenAIAuthManager
    @State private var relayToken = ""
    @State private var tokenMessage = ""
    @State private var showsUsageGuide = false
    @AppStorage("chatgptPlanWelcomeShown") private var welcomeShown = false
    @State private var showsPlanWelcome = false
    @State private var showsGenerationError = false
    @FocusState private var promptIsFocused: Bool
    private let languages = ["auto", "python", "typescript", "java", "swift", "javascript", "c", "cpp", "rust", "go"]
    private let languageNames = ["auto": "자동", "python": "Python", "typescript": "TypeScript", "java": "Java", "swift": "Swift", "javascript": "JavaScript", "c": "C", "cpp": "C++", "rust": "Rust", "go": "Go"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("먼저 예제로 화면을 확인하세요").font(.headline)
                    Text("GPT는 ChatGPT 구독 계정으로 로그인해 코드를 생성합니다. Claude의 앱 내 구독 OAuth는 공식적으로 지원되지 않습니다. 실제 키보드 입력에는 별도 수신 장치가 필요합니다.").font(.footnote)
                    Button("오프라인 예제 보기") { model.loadMockPreview() }
                        .accessibilityIdentifier("offlineSampleButton")
                        .disabled(model.isGenerating || model.phase.isActive)
                    if model.isMockPreview {
                        Label("미리보기 전용 · 키보드 전송 안 함", systemImage: "eye")
                            .foregroundStyle(.orange).accessibilityIdentifier("offlinePreviewStatus")
                    } else {
                        Label("검토·승인 후에만 전송", systemImage: "hand.raised.fill").foregroundStyle(.orange)
                    }
                }
                authenticationSection
                if model.connectionMode == .relay { relaySection }
                receiverSection
                generationSection
                previewSection
                transferSection
                Section("현재 상태") { Text(model.message).font(.callout).textSelection(.enabled) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("코드 키보드")
            .toolbar {
                if promptIsFocused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("입력 완료") { promptIsFocused = false }
                            .accessibilityIdentifier("dismissPromptKeyboardButton")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("사용법") { showsUsageGuide = true }.accessibilityIdentifier("usageGuideButton")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("긴급 중지", role: .destructive) { model.abort() }
                        .accessibilityHint("전송을 중단하거나 연결을 끊고 승인을 취소합니다. 이미 입력한 내용은 자동 재전송하지 않습니다.")
                }
            }
            .sheet(isPresented: $showsUsageGuide) { UsageGuideView() }
            .task { await auth.restoreModelsIfNeeded() }
            .onChange(of: auth.selectedAccountID) { _, _ in model.authenticationChanged() }
            .onChange(of: model.generationFailureID) { _, _ in showsGenerationError = true }
            .onChange(of: auth.isConnected) { _, connected in
                if !connected { model.authenticationChanged() }
                if connected && !welcomeShown { showsPlanWelcome = true }
            }
            .alert("ChatGPT 구독을 사용합니다", isPresented: $showsPlanWelcome) {
                Button("확인") { welcomeShown = true }
            } message: {
                Text("이 앱의 지원되는 AI 요청은 연결한 ChatGPT 계정의 사용량을 사용합니다. ChatGPT 설정의 ‘사용량’에서 앱 권한과 한도를 관리할 수 있습니다.")
            }
        }
    }

    private var authenticationSection: some View {
        Section("1. AI 계정 연결") {
            Picker("연결 방식", selection: $model.connectionMode) {
                ForEach(AIConnectionMode.allCases) { Text($0.rawValue).tag($0) }
            }.disabled(model.isGenerating || model.phase.isActive || auth.isBusy)
            if model.connectionMode == .subscription {
                Text("ChatGPT 구독 계정 로그인").font(.headline)
                Text(auth.status).font(.callout).accessibilityIdentifier("chatGPTAccountStatus")
                if !auth.accounts.isEmpty {
                    Picker("ChatGPT 계정", selection: Binding(
                        get: { auth.selectedAccountID ?? "" },
                        set: { model.authenticationChanged(); auth.selectAccount($0) })) {
                        Text("계정 선택").tag("")
                        ForEach(auth.accounts) { account in
                            Text("\(account.email ?? "ChatGPT 계정") · \(account.clientID.suffix(6))").tag(account.id)
                        }
                    }.disabled(auth.isBusy || model.isGenerating || model.phase.isActive)
                }
                Button("Continue with ChatGPT") {
                    model.authenticationChanged(); auth.signIn()
                }
                .accessibilityIdentifier("chatGPTSignInButton")
                .disabled(auth.isBusy || model.isGenerating || model.phase.isActive)
                Text("공식 로그인 창에서 직접 인증하고 구독 사용 권한을 허용하세요. 비밀번호를 이 앱에 입력하지 않습니다. 실제 로그인·권한 승인이 끝나야 연결됩니다.").font(.footnote)
                if auth.selectedAccount != nil {
                    HStack {
                        Button("선택 계정 다시 로그인") { model.authenticationChanged(); auth.reauthorizeSelected() }
                        Spacer()
                        Button("로그아웃", role: .destructive) { model.authenticationChanged(); auth.signOut() }
                    }.disabled(auth.isBusy || model.isGenerating || model.phase.isActive)
                }
                if auth.isBusy { Button("로그인 취소", role: .destructive) { auth.cancelSignIn() } }
                if auth.isConnected {
                    Label("ChatGPT 구독 사용 중", systemImage: "checkmark.shield")
                    if !auth.models.isEmpty {
                        Picker("사용할 GPT 모델", selection: $auth.selectedModel) {
                            ForEach(auth.models) { Text($0.displayName).tag($0.slug) }
                        }.disabled(model.isGenerating || model.phase.isActive || auth.isBusy)
                    }
                    Button("모델 목록 새로고침") { Task { await auth.loadModels() } }
                        .disabled(auth.isBusy || auth.isLoadingModels || model.isGenerating || model.phase.isActive)
                }
                Link("ChatGPT 사용량 관리", destination: URL(string: "https://chatgpt.com/settings/usage")!)
                Divider()
                Text("Claude 구독 로그인").font(.headline)
                Text("Anthropic은 자체 제작 앱에 Claude.ai 로그인을 넣거나 구독 세션을 중계하는 방식을 허용하지 않습니다. 이 앱에서는 Claude 구독 OAuth 연결을 제공하지 않습니다.")
                    .font(.footnote).accessibilityIdentifier("claudeOAuthLimitation")
                Link("Claude 공식 인증 정책", destination: URL(string: "https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use")!)
            } else {
                Text("이 방식은 별도 서버에 설정된 공식 API 인증을 사용합니다. 구독 계정 OAuth 로그인과는 별개입니다.").font(.footnote)
            }
        }
    }

    private var relaySection: some View {
        Section("선택 사항 · 기존 API 서버 연결") {
            Text("서버가 없으면 위의 ‘오프라인 예제 보기’를 먼저 사용하세요. 아래 주소는 예시입니다.").font(.footnote)
            TextField("서버 주소 · https://relay.example.org", text: $model.relayOrigin)
                .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .disabled(model.isGenerating || model.phase.isActive)
            SecureField("서버에서 발급한 접속 토큰", text: $relayToken)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack {
                Button("접속 토큰 저장") {
                    do {
                        let endpoint = try RelayClient.endpoint(model.relayOrigin)
                        try RelayTokenStore.save(relayToken, for: endpoint)
                        relayToken = ""
                        tokenMessage = "이 서버의 접속 토큰을 아이폰 보안 저장소에 저장했습니다."
                    } catch { tokenMessage = ClientError.userMessage(for: error) }
                }.disabled(model.phase.isActive || relayToken.isEmpty)
                Spacer()
                Button("토큰 삭제", role: .destructive) {
                    do {
                        try RelayTokenStore.delete(for: RelayClient.endpoint(model.relayOrigin))
                        relayToken = ""
                        tokenMessage = "보안 저장소에서 접속 토큰을 삭제했습니다."
                    } catch { tokenMessage = ClientError.userMessage(for: error) }
                }.disabled(model.phase.isActive)
            }
            if !tokenMessage.isEmpty { Text(tokenMessage).font(.footnote) }
            Text("기존 API 서버 방식의 공급자 키는 서버에 보관합니다. 이 칸에는 서버 접속 토큰을 입력하세요. 회사 자료나 비밀키는 질문에 넣지 마세요.").font(.footnote)
        }
    }

    private var receiverSection: some View {
        Section("2. 입력 장치 연결 · 별도 준비 필요") {
            Text(transport.status).font(.callout)
            Text("앱의 전송 기능을 구현한 수신 보드에서 등록 버튼을 누르고 안전한 페어링을 진행하세요. 일반 Nature80를 아이폰에 블루투스 키보드로 연결하는 것만으로는 코드 수신 기능이 생기지 않습니다.").font(.footnote)
            HStack {
                Button(transport.isScanning ? "장치 검색 중…" : "수신 장치 찾기") { transport.scan() }
                    .disabled(transport.isScanning || transport.isReady || model.phase.isActive)
                Spacer()
                Button("연결 끊기", role: .destructive) {
                    model.stop(reason: "사용자가 연결을 끊었습니다. 승인을 취소했습니다. 이미 입력된 내용은 직접 확인하세요.")
                }
            }
            if !transport.isReady {
                ForEach(transport.devices) { device in
                    Button { transport.connect(id: device.id) } label: {
                        VStack(alignment: .leading) {
                            Text("\(device.name) 연결")
                            Text(device.id.uuidString).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var generationSection: some View {
        Section("3. AI로 코드 만들기") {
            Picker("AI 선택", selection: $model.provider) {
                ForEach(AIProvider.allCases) { provider in Text(provider.title).tag(provider) }
            }.pickerStyle(.segmented).disabled(model.isGenerating || model.phase.isActive)
            if model.connectionMode == .subscription {
                if model.provider == .gpt {
                    Text(auth.isConnected ? "연결한 ChatGPT 구독으로 생성합니다." : "먼저 위에서 ChatGPT 계정 로그인을 완료하세요.").font(.footnote)
                } else {
                    Text("Claude의 앱 내 구독 OAuth 연결은 공식적으로 지원되지 않습니다.").font(.footnote).foregroundStyle(.orange)
                }
            }
            Picker("프로그래밍 언어", selection: $model.language) {
                ForEach(languages, id: \.self) { Text(languageNames[$0] ?? $0).tag($0) }
            }.disabled(model.isGenerating || model.phase.isActive)
            Text("원하는 코드를 한글로 설명하세요. 예: ‘숫자 목록을 정렬하는 Python 함수를 만들어줘’.").font(.footnote)
            TextEditor(text: $model.prompt).frame(minHeight: 100)
                .focused($promptIsFocused)
                .accessibilityLabel("AI에 보낼 질문").disabled(model.isGenerating || model.phase.isActive)
            if model.connectionMode == .subscription && model.provider == .gpt && auth.isConnected {
                if auth.isLoadingModels {
                    ProgressView("GPT 모델 목록을 불러오는 중…")
                } else if auth.models.isEmpty || auth.selectedModel.isEmpty {
                    Text(auth.status).font(.footnote).textSelection(.enabled)
                    Button("모델 불러오기") { Task { await auth.loadModels() } }
                        .accessibilityIdentifier("loadGenerationModelsButton")
                        .disabled(auth.isBusy || model.isGenerating || model.phase.isActive)
                } else {
                    Picker("코드 생성 모델", selection: $auth.selectedModel) {
                        ForEach(auth.models) { Text($0.displayName).tag($0.slug) }
                    }.disabled(model.isGenerating || model.phase.isActive || auth.isBusy)
                }
            }
            HStack {
                Button(model.isGenerating ? "코드 생성 중…" : "코드 생성") { promptIsFocused = false; model.generate() }
                    .accessibilityIdentifier("generateCodeButton")
                    .disabled(!model.canGenerate)
                Spacer()
                if model.isGenerating { Button("생성 취소", role: .destructive) { model.cancelGeneration() } }
            }
            if !model.isGenerating, let reason = model.generationBlockReason {
                Text(reason).font(.callout).foregroundStyle(.orange)
                    .accessibilityIdentifier("generationBlockReason")
            }
            if model.isGenerating {
                ProgressView("완료된 코드 응답을 기다리고 있습니다…")
            }
            if let error = model.generationError {
                Text(error)
                    .font(.callout).foregroundStyle(.red).textSelection(.enabled)
                    .accessibilityIdentifier("generationErrorMessage")
            } else {
                Text(model.generationStatus).font(.callout).textSelection(.enabled)
                    .accessibilityIdentifier("generationStatusMessage")
            }
            if !model.modelName.isEmpty { Text(model.modelName).font(.caption) }
        }
        .alert("코드 생성 실패", isPresented: $showsGenerationError) {
                Button("확인") { } // Dismissing the alert preserves the inline reason.
            } message: { Text(model.generationError ?? model.generationStatus) }
    }

    private var previewSection: some View {
        Section("4. 코드 선택·수정·승인") {
            if model.blocks.isEmpty && model.preview.isEmpty {
                Text("아직 생성된 코드가 없습니다.").font(.headline)
                Text("위의 코드 생성 영역에서 진행 상태와 실패 이유를 확인하세요. 실제 생성이 완료되어야 코드가 표시됩니다.").font(.callout)
            }
            if model.isMockPreview {
                Label("미리보기 전용 · 전송할 수 없습니다", systemImage: "eye").font(.headline).foregroundStyle(.orange)
            }
            ForEach(Array(model.blocks.enumerated()), id: \.element.id) { index, block in
                Button { model.selectBlock(block.id) } label: {
                    HStack {
                        Text("코드 \(index + 1) · \(block.language) · \(block.code.utf8.count)바이트")
                        Spacer()
                        if model.selectedBlockID == block.id { Image(systemName: "checkmark.circle.fill") }
                    }
                }.disabled(model.phase.isActive || model.isGenerating)
            }
            TextEditor(text: $model.preview).font(.system(.body, design: .monospaced))
                .textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 240)
                .accessibilityLabel("전송 전 확인할 코드").disabled(model.phase.isActive || model.isGenerating)
            Text("\(model.preview.utf8.count) / 16,384바이트. 현재 키보드 전송은 영문 ASCII 문자·줄바꿈·탭만 지원합니다. 코드를 수정하거나 선택을 바꾸면 승인이 취소됩니다.").font(.footnote)
            if (!model.blocks.isEmpty || !model.preview.isEmpty), let validation = model.validationMessage {
                Text(validation).font(.footnote).foregroundStyle(.red)
            }
            Text("PC 입력 언어를 영어(미국)로 바꾸고 한글 입력과 Caps Lock을 끄세요. 편집기의 커서 위치를 확인하고 자동 괄호·자동 들여쓰기·자동 서식을 끄세요. 입력 결과는 직접 비교해야 합니다.").font(.callout)
            Toggle("코드·커서·영문 입력·Caps Lock 꺼짐·편집기 설정을 확인했습니다", isOn: $model.reviewedSetup)
                .disabled(model.phase.isActive || model.isGenerating || model.isMockPreview)
            Button("이 코드 전송 승인") { model.approve() }
                .accessibilityIdentifier("approveCodeButton").disabled(!model.canApprove)
            if let approval = model.approval {
                Text("승인한 코드의 SHA-256: \(approval.shortHash)").font(.caption2.monospaced()).textSelection(.enabled)
            }
        }
    }

    private var transferSection: some View {
        Section("5. 장치로 전송·입력 시작") {
            Text(model.phase.rawValue).font(.headline)
            ProgressView("장치에 보낸 코드: \(model.sentBytes) / \(model.totalBytes)바이트", value: Double(model.sentBytes), total: Double(max(1, model.totalBytes)))
            ProgressView("키 입력 전송: \(model.typedBytes) / \(model.totalBytes)바이트", value: Double(model.typedBytes), total: Double(max(1, model.totalBytes)))
            Button("승인한 코드를 장치로 전송") { model.bufferApprovedCode() }.disabled(!model.canBuffer)
            Text("이 단계에서는 코드를 장치에 저장·검증합니다. 실제 타이핑은 별도로 시작해야 합니다.").font(.footnote)
            if model.phase == .armed || model.phase == .starting {
                Text("수신 보드의 물리 확인 버튼을 누른 뒤 5초 안에 ‘입력 시작’을 누르세요. 준비 후 15초 동안 아무 동작이 없으면 중단됩니다.").font(.callout).foregroundStyle(.orange)
                Button("입력 시작") { model.start() }.disabled(model.phase != .armed || model.isBusy)
            }
            if model.phase == .typing || model.phase == .pausing {
                Button("일시 정지") { model.pause() }.disabled(model.phase != .typing || model.isBusy)
            }
            if model.phase == .paused || model.phase == .resuming {
                Text("이미 입력된 내용과 커서를 확인하세요. 수신 보드의 확인 버튼을 다시 누른 뒤 5초 안에 ‘입력 재개’를 누르세요. 입력된 문자를 자동으로 반복하지 않습니다.").font(.callout)
                Toggle("확인한 동일 코드의 입력 재개에 동의합니다", isOn: $model.resumeConsent).disabled(model.isBusy)
                Button("입력 재개") { model.resume() }.disabled(model.phase != .paused || !model.resumeConsent || model.isBusy)
            }
            Button("입력 중단·연결 끊기", role: .destructive) { model.abort() }
            Text("앱을 벗어나거나 연결이 끊기거나 오류가 발생하면 전송과 승인을 취소합니다. 입력이 일부 남아 있을 수 있으므로 직접 확인하세요. 자동 재시작하지 않습니다.").font(.footnote)
        }
    }
}
