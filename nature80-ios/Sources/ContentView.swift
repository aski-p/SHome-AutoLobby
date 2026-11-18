import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var model: ClientModel
    @ObservedObject var transport: BLETransport
    @ObservedObject var auth: OpenAIAuthManager
    @State private var relayToken = ""
    @State private var tokenMessage = ""
    @State private var showsUsageGuide = false
    @State private var showsMacroRehearsal = false
    @State private var rehearsalCode: String?
    @State private var showsSettings = false
    @State private var copiedCode = false
    @AppStorage("chatgptPlanWelcomeShown") private var welcomeShown = false
    @AppStorage("keyboardAppearance") private var keyboardAppearance = "system"
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsPlanWelcome = false
    @State private var showsGenerationError = false
    @FocusState private var promptIsFocused: Bool
    @FocusState private var codeIsFocused: Bool
    private let languages = ["auto", "python", "typescript", "java", "swift", "javascript", "c", "cpp", "rust", "go"]
    private let languageNames = ["auto": "자동", "python": "Python", "typescript": "TypeScript", "java": "Java", "swift": "Swift", "javascript": "JavaScript", "c": "C", "cpp": "C++", "rust": "Rust", "go": "Go"]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        introduction
                        macroRehearsalEntry
                        accountSummary
                        receiverSection
                        generationSection
                        previewSection.id("preview")
                        transferSection
                        DisclosureGroup("상태 자세히 보기") {
                            Text(model.message).font(.footnote).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        }.font(.subheadline).padding(.horizontal, 4)
                    }
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 16).padding(.vertical, 20)
                    .frame(maxWidth: .infinity)
                }
                .background(KeyboardPalette.canvas)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.isMockPreview) { _, preview in
                    if preview { proxy.scrollTo("preview", anchor: .top) }
                }
                .onChange(of: model.isGenerating) { wasGenerating, generating in
                    if wasGenerating && !generating && model.generationError == nil && !model.preview.isEmpty {
                        dismissKeyboard(); proxy.scrollTo("preview", anchor: .top)
                    }
                }
            }
            .navigationTitle("코드 키보드")
            .navigationBarTitleDisplayMode(.inline)
            .tint(KeyboardPalette.accent)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showsUsageGuide = true } label: { Image(systemName: "questionmark.circle") }
                        .accessibilityLabel("사용법").accessibilityIdentifier("usageGuideButton")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismissKeyboard(); showsSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("계정 및 연결 설정").accessibilityIdentifier("settingsButton")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("입력 완료") { dismissKeyboard() }.accessibilityIdentifier("dismissPromptKeyboardButton")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { emergencyBar }
            .sheet(isPresented: $showsUsageGuide) { UsageGuideView(onStop: { model.abort() }) }
            .sheet(isPresented: $showsMacroRehearsal, onDismiss: { rehearsalCode = nil }) {
                MacroRehearsalView(selectedCode: rehearsalCode)
            }
            .sheet(isPresented: $showsSettings) { settingsSheet }
            .task { await auth.restoreModelsIfNeeded() }
            .onChange(of: auth.selectedAccountID) { _, _ in model.authenticationChanged() }
            .onChange(of: model.generationFailureID) { _, _ in showsGenerationError = true }
            .onChange(of: model.preview) { _, _ in copiedCode = false }
            .onChange(of: auth.isConnected) { _, connected in
                if !connected { model.authenticationChanged() }
                if connected && !welcomeShown { showsPlanWelcome = true }
            }
            .alert("ChatGPT 구독을 사용합니다", isPresented: $showsPlanWelcome) {
                Button("확인") { welcomeShown = true }
            } message: {
                Text("지원되는 AI 요청은 연결한 ChatGPT 계정의 사용량을 사용합니다. ChatGPT 설정의 ‘사용량’에서 앱 권한과 한도를 관리할 수 있습니다.")
            }
        }
        .preferredColorScheme(selectedColorScheme)
    }

    private var selectedColorScheme: ColorScheme? {
        switch keyboardAppearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
    private var appearanceName: String {
        switch keyboardAppearance {
        case "light": return "라이트"
        case "dark": return "다크"
        default: return "시스템"
        }
    }
    private var appVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "앱 버전 \(version) (\(build))"
    }
    private func dismissKeyboard() { promptIsFocused = false; codeIsFocused = false }
    private var introduction: some View {
        VStack(alignment: .leading, spacing: 16) {
            if dynamicTypeSize.isAccessibilitySize {
                Text("GPT의 작업 계획을 확인하고 키보드로 입력하세요.")
                    .font(.body).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("accessibleIntroduction")
            } else {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("GPT와 작업을 정하고,\n키보드로 실행하세요.").font(.title2.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("계획을 확인하고 한 단계씩 입력하세요.").font(.subheadline).foregroundStyle(KeyboardPalette.secondaryInk)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if let art = UIImage(named: "KeyboardHero") {
                        Image(uiImage: art).resizable().scaledToFit()
                    } else {
                        Image(systemName: "keyboard").resizable().scaledToFit()
                            .foregroundStyle(KeyboardPalette.accent).padding(12)
                    }
                }.frame(width: 104, height: 88).accessibilityHidden(true)
            }
            }
            Label(transport.isReady ? "수신 키보드 연결됨" : "키보드 연결 전", systemImage: transport.isReady ? "checkmark.circle.fill" : "keyboard")
                .font(.subheadline.weight(.medium)).foregroundStyle(transport.isReady ? KeyboardPalette.accent : KeyboardPalette.secondaryInk)
                .accessibilityIdentifier("keyboardConnectionSummary")
            Button { dismissKeyboard(); model.loadMockPreview() } label: {
                Label("오프라인 예제 보기", systemImage: "doc.text.magnifyingglass")
            }.buttonStyle(KeyboardActionStyle()).accessibilityIdentifier("offlineSampleButton")
                .disabled(model.isGenerating || model.phase.isActive)
            if model.isGenerating || model.phase.isActive {
                Text("현재 작업을 마치거나 중단한 뒤 예제를 열 수 있습니다.").font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk)
            }
        }.padding(.horizontal, 4)
    }

    private var macroRehearsalEntry: some View {
        Button {
            dismissKeyboard()
            rehearsalCode = model.approval.map { String(decoding: $0.bytes, as: UTF8.self) }
            showsMacroRehearsal = true
        } label: {
            HStack(spacing: 14) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Image("AuraMacroHero").resizable().scaledToFill()
                        .frame(width: 78, height: 72).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Aura 매크로 연습").font(.headline)
                    Text("아이폰에서 BLE 저장과 USB 입력 재현")
                        .font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
                    .foregroundStyle(KeyboardPalette.accent).accessibilityHidden(true)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(KeyboardPalette.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(KeyboardPalette.accent.opacity(0.18)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("openMacroRehearsal")
        .disabled(model.phase.isActive || model.isBusy)
    }

    private var accountSummary: some View {
        KeyboardSection(number: 1, title: "AI 계정 연결", subtitle: "작업을 제안할 GPT 계정을 연결하세요") {
            Label(model.connectionMode == .relay ? "기존 API 서버 방식" : auth.isConnected ? "ChatGPT 계정 연결됨" : "ChatGPT 로그인 전",
                  systemImage: auth.isConnected && model.connectionMode == .subscription ? "checkmark.shield" : "person.crop.circle")
                .font(.subheadline.weight(.medium))
            Button { dismissKeyboard(); showsSettings = true } label: {
                Label(auth.isConnected ? "계정 및 모델 관리" : "AI 연결 설정", systemImage: "slider.horizontal.3")
            }.buttonStyle(KeyboardActionStyle(primary: !auth.isConnected))
                .accessibilityIdentifier("openAISettingsButton")
            Text("계정 로그인·모델 선택·API 서버 설정을 한곳에서 관리합니다.")
                .font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk)
        }
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("화면") {
                    Picker("화면 모드", selection: $keyboardAppearance) {
                        Text("시스템").tag("system")
                        Text("라이트").tag("light")
                        Text("다크").tag("dark")
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("appearancePicker")
                    .accessibilityValue(appearanceName)
                }
                authenticationSection
                if model.connectionMode == .relay { relaySection }
                Section {
                    Text(appVersionLabel).font(.footnote)
                        .foregroundStyle(KeyboardPalette.secondaryInk)
                        .accessibilityIdentifier("appVersionLabel")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { emergencyBar }
            .navigationTitle("계정 및 연결 설정").navigationBarTitleDisplayMode(.inline)
            .tint(KeyboardPalette.accent)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { showsSettings = false }.accessibilityIdentifier("closeSettingsButton")
                }
            }
        }
    }

    private var receiverSection: some View {
        KeyboardSection(number: 2, title: "키보드 연결", subtitle: "수신 펌웨어가 준비된 키보드를 찾습니다") {
            Text(transport.status).font(.subheadline).textSelection(.enabled)
            Button { dismissKeyboard(); transport.scan() } label: {
                Label(transport.isScanning ? "키보드 검색 중…" : "수신 장치 찾기", systemImage: "antenna.radiowaves.left.and.right")
            }.buttonStyle(KeyboardActionStyle(primary: !transport.isReady))
                .accessibilityIdentifier("scanReceiverButton")
                .disabled(transport.isScanning || transport.isReady || model.phase.isActive)
            if transport.isScanning { ProgressView("연결 가능한 장치를 찾고 있습니다") }
            if model.phase.isActive { KeyboardNotice(text: "전송을 마치거나 중단한 뒤 새 장치를 검색하세요.") }
            if !transport.isReady {
                ForEach(transport.devices) { device in
                    Button { transport.connect(id: device.id) } label: {
                        HStack {
                            Image(systemName: "keyboard")
                            Text("\(device.name) 연결").frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                        }
                    }.buttonStyle(KeyboardActionStyle()).disabled(model.phase.isActive)
                        .accessibilityHint("선택한 수신 장치와 안전한 연결을 시작합니다")
                }
            }
            DisclosureGroup("Nature80 연결 전에 확인") {
                Text("기존 Aura 보드의 수신 펌웨어를 준비하고 USB로 PC에 연결해야 합니다. 일반 블루투스 페어링만으로는 앱의 코드를 받을 수 없습니다. 현재 원보드 이식은 진행 중입니다. 준비된 펌웨어의 물리 등록 절차를 따라 연결하세요.")
                    .font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk).padding(.top, 8)
            }.font(.subheadline)
            Button("연결 끊기", role: .destructive) {
                model.stop(reason: "사용자가 연결을 끊었습니다. 승인을 취소했습니다. 이미 입력된 내용은 직접 확인하세요.")
            }.frame(minHeight: 44)
        }
    }

    private var generationSection: some View {
        KeyboardSection(number: 3, title: "GPT에 작업 요청", subtitle: "원하는 작업을 한글로 설명하세요") {
            Picker("요청 방식", selection: $model.generationKind) {
                ForEach(GenerationKind.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(model.isGenerating || model.phase.isActive)
                .accessibilityIdentifier("generationKindPicker")
            Picker("AI 선택", selection: $model.provider) {
                ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).disabled(model.isGenerating || model.phase.isActive)
            Picker("프로그래밍 언어", selection: $model.language) {
                ForEach(languages, id: \.self) { Text(languageNames[$0] ?? $0).tag($0) }
            }.disabled(model.isGenerating || model.phase.isActive)
            if model.connectionMode == .subscription && model.provider == .gpt && auth.isConnected {
                if auth.isLoadingModels { ProgressView("GPT 모델 불러오는 중…") }
                else if auth.models.isEmpty || auth.selectedModel.isEmpty {
                    Text(auth.status).font(.footnote)
                    Button("모델 불러오기") { Task { await auth.loadModels() } }
                        .buttonStyle(KeyboardActionStyle()).accessibilityIdentifier("loadGenerationModelsButton")
                        .disabled(auth.isBusy || model.isGenerating || model.phase.isActive)
                } else {
                    Picker("GPT 모델", selection: $auth.selectedModel) {
                        ForEach(auth.models) { Text($0.displayName).tag($0.slug) }
                    }.disabled(model.isGenerating || model.phase.isActive || auth.isBusy)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(model.generationKind == .taskPlan ? "어떤 작업을 할까요?" : "어떤 코드를 만들까요?").font(.subheadline.weight(.medium))
                ZStack(alignment: .topLeading) {
                    if model.prompt.isEmpty {
                        Text("예: 숫자 목록을 정렬하는 Python 함수를 만들어줘")
                            .font(.body).foregroundStyle(KeyboardPalette.secondaryInk).padding(.horizontal, 12).padding(.vertical, 16)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    TextEditor(text: $model.prompt).scrollContentBackground(.hidden)
                        .padding(4).frame(height: 124).focused($promptIsFocused)
                        .accessibilityLabel("AI에 보낼 질문").disabled(model.isGenerating || model.phase.isActive)
                }.background(KeyboardPalette.inset, in: RoundedRectangle(cornerRadius: 10))
            }
            Button { dismissKeyboard(); model.generate() } label: {
                Label(model.isGenerating ? "응답을 기다리는 중…" : model.generationKind == .taskPlan ? "작업 계획 제안받기" : "코드 생성", systemImage: model.generationKind == .taskPlan ? "list.bullet.rectangle" : "curlybraces")
            }.buttonStyle(KeyboardActionStyle(primary: true))
                .accessibilityIdentifier("generateCodeButton").disabled(!model.canGenerate)
            if model.isGenerating {
                ProgressView("완료된 AI 응답을 기다리고 있습니다")
                Button("생성 취소", role: .destructive) { model.cancelGeneration() }.frame(minHeight: 44)
            } else if let reason = model.generationBlockReason {
                KeyboardNotice(text: reason, symbol: "info.circle")
                    .accessibilityIdentifier("generationBlockReason")
            }
            if let error = model.generationError {
                KeyboardNotice(text: error, symbol: "exclamationmark.circle", error: true)
                    .textSelection(.enabled).accessibilityIdentifier("generationErrorMessage")
            } else {
                Text(model.generationStatus).font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk)
                    .textSelection(.enabled).accessibilityIdentifier("generationStatusMessage")
            }
            if !model.modelName.isEmpty { Text(model.modelName).font(.caption).foregroundStyle(KeyboardPalette.secondaryInk) }
        }
        .alert(model.generationKind == .taskPlan ? "작업 계획 요청 실패" : "코드 생성 실패", isPresented: $showsGenerationError) {
            Button("확인") { }
        } message: { Text(model.generationError ?? model.generationStatus) }
    }

    private var codeLineCount: Int { model.preview.isEmpty ? 0 : model.preview.components(separatedBy: "\n").count }
    private var editorHeight: CGFloat { min(280, max(120, CGFloat(codeLineCount) * 22 + 32)) }
    private var approvalReason: String? {
        if model.canApprove { return nil }
        if model.isMockPreview { return "오프라인 예제는 미리보기 전용입니다. 승인하거나 전송할 수 없습니다." }
        if model.isGenerating || model.isBusy || model.phase.isActive { return "현재 작업을 마치거나 중단한 뒤 승인하세요." }
        if model.selectedBlockID == nil { return "입력할 단계나 코드 블록을 먼저 선택하세요." }
        if let validation = model.validationMessage { return validation }
        return "사전 조건과 아래 확인 항목을 검토한 뒤 입력을 승인하세요."
    }
    private var previewSection: some View {
        KeyboardSection(number: 4, title: "계획 검토·입력 승인", subtitle: "한 단계씩 내용을 확인하고 입력합니다") {
            if let plan = model.taskPlan {
                Text(plan.summary).font(.headline).textSelection(.enabled)
                    .accessibilityIdentifier("taskPlanSummary")
                KeyboardNotice(text: "PC 화면은 읽지 않습니다. 입력 위치와 결과를 직접 확인하세요. 다음 단계는 자동 실행하지 않습니다.")
            }
            if model.blocks.isEmpty && model.preview.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label(model.generationKind == .taskPlan ? "아직 제안된 작업 계획이 없습니다." : "아직 생성된 코드가 없습니다.", systemImage: "doc.text").font(.headline)
                    Text("작업 계획을 요청하거나 오프라인 예제로 입력 화면을 확인하세요.")
                        .font(.subheadline).foregroundStyle(KeyboardPalette.secondaryInk)
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(KeyboardPalette.inset, in: RoundedRectangle(cornerRadius: 10))
            }
            if model.isMockPreview {
                Label("미리보기 전용 · 키보드 전송 안 함", systemImage: "eye")
                    .font(.subheadline).accessibilityIdentifier("offlinePreviewStatus")
            }
            ForEach(Array(model.blocks.enumerated()), id: \.element.id) { index, block in
                Button { model.selectBlock(block.id) } label: {
                    HStack(alignment: .top) {
                        Image(systemName: model.selectedBlockID == block.id ? "checkmark.circle.fill" : "circle")
                        Text(model.taskPlan.map { "\(index + 1). " + $0.steps[index].title } ?? "코드 \(index + 1) · \(block.language)").frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(block.code.utf8.count) B").font(.caption.monospacedDigit())
                    }
                }.buttonStyle(KeyboardActionStyle()).disabled(model.phase.isActive || model.isGenerating)
                    .accessibilityValue(model.selectedBlockID == block.id ? "선택됨" : "선택 안 됨")
                    .accessibilityIdentifier("inputStepButton-\(index + 1)")
            }
            if let step = model.selectedTaskStep {
                VStack(alignment: .leading, spacing: 8) {
                    Text("이 단계의 사전 조건").font(.subheadline.weight(.semibold))
                    ForEach(Array(step.preconditions.enumerated()), id: \.offset) { _, condition in
                        Label(condition, systemImage: "square").font(.body)
                    }
                    if model.selectedStepWasEdited {
                        Text("사용자 수정 내용 · GPT 원문과 다릅니다").font(.footnote)
                            .foregroundStyle(KeyboardPalette.secondaryInk)
                    }
                }.accessibilityIdentifier("taskStepPreconditions")
            }
            if !model.preview.isEmpty || !model.blocks.isEmpty {
                VStack(spacing: 0) {
                    HStack {
                        Text("\(codeLineCount)줄 · \(model.preview.utf8.count) / 16,384 B")
                            .font(.caption.monospacedDigit()).foregroundStyle(KeyboardPalette.secondaryInk)
                        Spacer(minLength: 8)
                        Button { UIPasteboard.general.string = model.preview; copiedCode = true } label: {
                            Label(copiedCode ? "복사됨" : "복사", systemImage: copiedCode ? "checkmark" : "doc.on.doc")
                                .font(.subheadline).frame(minHeight: 44)
                        }.accessibilityIdentifier("copyCodeButton").disabled(model.preview.isEmpty)
                    }.padding(.horizontal, 12)
                    Divider()
                    TextEditor(text: $model.preview).font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden).padding(8).frame(height: editorHeight)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().focused($codeIsFocused)
                        .accessibilityLabel("전송 전 확인할 코드").disabled(model.phase.isActive || model.isGenerating)
                }.background(KeyboardPalette.inset, in: RoundedRectangle(cornerRadius: 10))
            }
            Text("영문 ASCII·줄바꿈·탭만 입력합니다. 줄바꿈과 탭은 실제 Enter·Tab 키입니다. 터미널에서는 명령이 실행될 수 있으니 대상 편집기와 커서를 확인하세요. 수정·단계 전환 시 승인이 취소됩니다.")
                .font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk)
            DisclosureGroup("PC 입력 준비 확인") {
                Text("입력 언어: 영어(미국)\n한글 입력과 Caps Lock: 꺼짐\n편집기: 커서 위치 확인, 자동 괄호·들여쓰기·서식 꺼짐\n입력 후에는 원문과 직접 비교하세요.")
                    .font(.subheadline).padding(.top, 8)
            }.font(.subheadline)
            Toggle(isOn: $model.reviewedSetup) {
                Text("단계의 사전 조건·입력 내용·커서·영문 입력·Caps Lock 꺼짐·편집기 설정을 확인했습니다").font(.subheadline)
            }.disabled(model.phase.isActive || model.isGenerating || model.isMockPreview)
            Button { dismissKeyboard(); model.approve() } label: {
                Label(model.approval == nil ? "이 내용 입력 승인" : "입력 승인됨", systemImage: "checkmark.shield")
            }.buttonStyle(KeyboardActionStyle(primary: true))
                .accessibilityIdentifier("approveCodeButton").disabled(!model.canApprove)
            if let reason = approvalReason {
                KeyboardNotice(text: reason).accessibilityIdentifier("approvalBlockReason")
            }
            if let approval = model.approval {
                Text("승인 코드 SHA-256  \(approval.shortHash)").font(.caption.monospaced()).textSelection(.enabled)
            }
        }
    }

    private var transferSection: some View {
        KeyboardSection(number: 5, title: "전송·입력", subtitle: "승인한 내용 전송 후 물리 확인으로 입력합니다") {
            Text(model.phase.rawValue).font(.headline).accessibilityIdentifier("transferPhaseStatus")
            ProgressView("코드 전송  \(model.sentBytes) / \(model.totalBytes) B", value: Double(model.sentBytes), total: Double(max(1, model.totalBytes)))
            ProgressView("키 입력  \(model.typedBytes) / \(model.totalBytes) B", value: Double(model.typedBytes), total: Double(max(1, model.totalBytes)))
            Button { dismissKeyboard(); model.bufferApprovedCode() } label: {
                Label("승인한 내용을 장치로 전송", systemImage: "arrow.up.doc")
            }.buttonStyle(KeyboardActionStyle(primary: true)).disabled(!model.canBuffer)
                .accessibilityIdentifier("sendApprovedCodeButton")
            if !model.canBuffer && !model.phase.isActive {
                KeyboardNotice(text: model.isMockPreview ? "예제는 전송할 수 없습니다." : !transport.isReady ? "수신 펌웨어가 준비된 키보드를 먼저 연결하세요." : model.isBusy || model.isGenerating || transport.hasPendingExchange ? "현재 작업이 끝날 때까지 기다려 주세요." : "실제 입력 내용을 검토하고 승인을 완료하세요.")
                    .accessibilityIdentifier("transferBlockReason")
            }
            Text("전송만으로 타이핑하지 않습니다. 장치가 코드를 저장·검증한 뒤 별도로 시작합니다.").font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk)
            if model.phase == .armed || model.phase == .starting {
                KeyboardNotice(text: "키보드의 물리 확인 절차 후 5초 안에 입력을 시작하세요. 준비 상태에서 15초간 동작이 없으면 중단됩니다.", symbol: "hand.tap")
                Button("입력 시작") { model.start() }.buttonStyle(KeyboardActionStyle(primary: true))
                    .disabled(model.phase != .armed || model.isBusy)
            }
            if model.phase == .typing || model.phase == .pausing {
                Button("일시 정지") { model.pause() }.buttonStyle(KeyboardActionStyle())
                    .disabled(model.phase != .typing || model.isBusy)
            }
            if model.phase == .paused || model.phase == .resuming {
                KeyboardNotice(text: "이미 입력된 내용과 커서를 확인하고 물리 확인을 다시 진행하세요. 5초 안에 재개해야 하며, 입력한 문자는 자동 반복하지 않습니다.")
                Toggle("확인한 동일 코드의 입력 재개에 동의합니다", isOn: $model.resumeConsent).disabled(model.isBusy)
                Button("입력 재개") { model.resume() }.buttonStyle(KeyboardActionStyle(primary: true))
                    .disabled(model.phase != .paused || !model.resumeConsent || model.isBusy)
            }
            DisclosureGroup("중단하면 어떻게 되나요?") {
                Text("앱을 벗어나거나 연결이 끊기거나 오류가 발생하면 전송과 승인을 취소합니다. 일부 입력은 남을 수 있으므로 직접 확인하세요. 자동 재시작하지 않습니다.")
                    .font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk).padding(.top, 8)
            }.font(.subheadline)
        }
    }

    private var emergencyBar: some View {
        Button(role: .destructive) { dismissKeyboard(); model.abort() } label: {
            Label("긴급 중지", systemImage: "stop.circle.fill")
        }.buttonStyle(KeyboardActionStyle(destructive: true))
            .accessibilityIdentifier("emergencyStopButton")
            .accessibilityHint("전송과 연결을 끊고 승인을 취소합니다. 이미 입력된 내용은 직접 확인하세요.")
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.bar)
    }

    private var authenticationSection: some View {
        Section("AI 계정 연결") {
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
            Text("실제 HTTPS 서버 주소와 접속 토큰을 입력하세요. 아래 주소는 예시입니다.").font(.footnote)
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

}
