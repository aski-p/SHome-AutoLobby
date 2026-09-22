import SwiftUI
import UIKit
import AVFoundation
import PhotosUI
import Vision

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        LobbyController.shared.handleLaunch(background: options?[.bluetoothCentrals] != nil || options?[.location] != nil)
        return true
    }
}
@main struct AutoLobbyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ContentView: View {
    @StateObject private var model = LobbyController.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showRegistration = false
    @State private var showScanner = false
    @State private var showDelete = false
    @State private var draft = ""
    @State private var scannedDraft = ""
    @State private var revealDraft = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                registrationSection
                controlSection
                automaticSection
                nearbySection
                diagnosticsSection
                Section("상태 로그") {
                    ForEach(model.logs.prefix(60)) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.time, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
                            Text(entry.message).textSelection(.enabled)
                        }.font(.caption.monospaced())
                    }
                }
            }
            .navigationTitle("AutoLobby")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Text("v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")).font(.caption).foregroundStyle(.secondary) } }
            .onAppear { model.lifecycle(foreground: true) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.lifecycle(foreground: true) }
                else if phase == .background { model.lifecycle(foreground: false) }
            }
            .onChange(of: photo) { _, item in loadPhoto(item) }
            .sheet(isPresented: $showRegistration, onDismiss: { draft = ""; revealDraft = false }) { registrationSheet }
            .sheet(isPresented: $showScanner, onDismiss: {
                if !scannedDraft.isEmpty { draft = scannedDraft; scannedDraft = ""; showRegistration = true }
            }) {
                NavigationStack {
                    QRScanner { result in
                        switch result {
                        case .success(let raw): scannedDraft = raw
                        case .failure(let error): model.alert = error.localizedDescription
                        }
                        showScanner = false
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("등록 QR 촬영")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { showScanner = false } } }
                }
            }
            .alert("AutoLobby", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
                Button("확인", role: .cancel) { model.alert = nil }
            } message: { Text(model.alert ?? "") }
            .confirmationDialog("이 아이폰의 등록 QR을 삭제할까요?", isPresented: $showDelete, titleVisibility: .visible) {
                Button("등록 삭제", role: .destructive) { model.deleteQR() }
            }
        }
    }
    private var registrationSection: some View {
        Section("등록된 로비폰") {
            if let r = model.registration {
                Label("\(r.dong)동 \(r.ho)호", systemImage: "building.2")
                Text("UUID \(r.uuids.count)개 · 비밀번호는 Keychain에 보관").font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("등록 UUID 확인") {
                    ForEach(r.uuids, id: \.self) { Text($0.uuidString).font(.caption.monospaced()).textSelection(.enabled) }
                    if let modelName = r.model, !modelName.isEmpty { Text(modelName).font(.caption) }
                }
            } else { Text("관리실/공식 앱에서 발급받은 본인 등록 QR을 사용하세요.") }
            HStack {
                Button { showScanner = true } label: { Label("QR 촬영", systemImage: "qrcode.viewfinder") }
                Spacer()
                PhotosPicker(selection: $photo, matching: .images) { Label("QR 사진", systemImage: "photo") }
            }.buttonStyle(.borderless)
            Button("QR 직접 입력 / 붙여넣기") { draft = ""; showRegistration = true }
        }
    }
    private var controlSection: some View {
        Section("문열기") {
            Label(model.status, systemImage: model.busy ? "antenna.radiowaves.left.and.right" : "door.left.hand.open")
            if !model.lastResult.isEmpty { Text(model.lastResult).font(.callout).foregroundStyle(.secondary) }
            Button { model.openNearest() } label: {
                Label("수동 문열기", systemImage: "key.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
            }.buttonStyle(.borderedProminent).disabled(model.registration == nil || model.busy)
            if model.canConfirmPhysicalOpen {
                Button("실제로 문이 열렸습니다 · 확인") { model.confirmPhysicalOpen() }
            }
            HStack {
                Button("주변 검색") { model.startScan() }
                Spacer()
                Button("모두 중지", role: .destructive) { model.stopAll() }
            }.buttonStyle(.borderless)
            Text("쓰기 성공과 실제 문 개방은 다릅니다. 로비폰 앞에서 수동 테스트 후 실제 개방을 확인하세요.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var automaticSection: some View {
        Section("접근 시 자동 문열림") {
            Toggle("자동 문열림", isOn: Binding(get: { model.automatic }, set: { model.setAutomatic($0) }))
                .disabled(!model.manuallyVerified)
            if !model.manuallyVerified { Text("수동 테스트 → 실제 개방 확인 후 활성화할 수 있습니다.").font(.caption).foregroundStyle(.secondary) }
            HStack { Text("근접 기준"); Spacer(); Text("\(Int(model.threshold)) dBm").monospacedDigit() }
            Slider(value: $model.threshold, in: -85 ... -45, step: 1)
            Text("기본 -74 dBm · 숫자가 커질수록 더 가까이 접근해야 실행됩니다.").font(.caption).foregroundStyle(.secondary)
            Toggle("한 번 요청 후 멀어져야 다시 실행", isOn: $model.oncePerApproach)
            Text("요청 간격 6초. 위 옵션을 끄면 근접 상태에서 반복 요청할 수 있습니다. 자동 오류 3회면 중지합니다.").font(.caption).foregroundStyle(.secondary)
            LabeledContent("Bluetooth", value: model.bluetoothStatus)
            Text("위치: \(model.locationStatus)").font(.caption)
            Button("백그라운드 위치 권한 요청") { model.requestLocationPermission() }
            Button("아이폰 설정 열기") { model.openSettings() }
            Text("화면 잠금 상태는 위치 ‘항상’, Bluetooth, 백그라운드 앱 새로고침이 필요합니다. iOS 실행 제한과 로비폰 광고 방식 때문에 자동 작동은 실기기 검증이 필요합니다. 앱을 강제 종료하지 마세요.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var nearbySection: some View {
        Section("주변 로비폰") {
            if model.nearby.isEmpty { Text("주변 검색 또는 수동 문열기를 누르세요.").foregroundStyle(.secondary) }
            ForEach(model.nearby) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(item.name).font(.headline); Spacer(); Text("\(item.rssi) dBm").monospacedDigit() }
                    Text(item.service == nil ? "이름만 일치 · GATT 확인 전 자동 전송 금지" : "등록 UUID/이전 확인 장치 일치 · 연결 시 다시 검증")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("이 로비폰 문열기") { model.open(item.id) }
                        Spacer()
                        Button("읽기 전용 진단") { model.open(item.id, diagnostic: true) }
                    }.buttonStyle(.borderless).disabled(model.busy)
                }
            }
        }
    }
    private var diagnosticsSection: some View {
        Section("진단 / 관리") {
            Button("진단 값 다시 읽기") { model.readAgain() }
            ShareLink(item: model.exportLog) { Label("진단 로그 공유", systemImage: "square.and.arrow.up") }
            Button("로그 지우기") { model.clearLogs() }
            Button("등록 삭제", role: .destructive) { showDelete = true }
            Text("공유 로그에 QR 원문·세대 비밀번호·암호화 전송값을 포함하지 않습니다. 네트워크 서버로 QR을 보내지 않습니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var registrationSheet: some View {
        NavigationStack {
            Form {
                Section("본인에게 발급된 등록 QR") {
                    if revealDraft {
                        TextEditor(text: $draft).frame(minHeight: 120).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        SecureField("QR 문자열", text: $draft).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Toggle("입력값 표시", isOn: $revealDraft)
                    Button("클립보드에서 붙여넣기") { draft = UIPasteboard.general.string ?? "" }
                    Text("동,호수,비밀번호,UUID개수,UUID목록[,모델명]\n호수 앞자리 0을 지우지 마세요. QR 저장은 로비폰의 출입 권한을 새로 발급하는 기능이 아닙니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("QR 검증 후 저장") {
                    do {
                        _ = try LobbyRegistration.parse(draft)
                        model.saveQR(draft)
                        if model.alert == nil { draft = ""; showRegistration = false }
                    } catch { model.alert = error.localizedDescription }
                }.disabled(draft.isEmpty)
            }.navigationTitle("QR 등록")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { showRegistration = false } } }
        }
    }
    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item = item else { return }
        Task { @MainActor in
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw LobbyError("사진을 불러오지 못했습니다.") }
                let request = VNDetectBarcodesRequest(); request.symbologies = [.qr]
                try VNImageRequestHandler(data: data, options: [:]).perform([request])
                let values = Set((request.results ?? []).compactMap(\.payloadStringValue).filter { (try? LobbyRegistration.parse($0)) != nil })
                guard values.count == 1, let raw = values.first else {
                    throw LobbyError(values.isEmpty ? "사진에서 유효한 등록 QR을 찾지 못했습니다." : "등록 QR이 여러 개입니다. 하나만 나오게 잘라서 선택하세요.")
                }
                draft = raw; showRegistration = true
            } catch { model.alert = error.localizedDescription }
            photo = nil
        }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    let completion: (Result<String, Error>) -> Void
    func makeUIViewController(context: Context) -> QRScannerController { QRScannerController(completion: completion) }
    func updateUIViewController(_ controller: QRScannerController, context: Context) {}
    static func dismantleUIViewController(_ controller: QRScannerController, coordinator: ()) { controller.stop() }
}
final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "AutoLobby.camera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var delivered = false
    private var cancelled = false
    private let completion: (Result<String, Error>) -> Void
    init(completion: @escaping (Result<String, Error>) -> Void) { self.completion = completion; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self = self, !self.cancelled else { return }
                if allowed { self.configure() } else { self.deliver(.failure(LobbyError("설정에서 카메라 접근을 허용하세요."))) }
            }
        }
    }
    private func configure() {
        do {
            guard let camera = AVCaptureDevice.default(for: .video) else { throw LobbyError("사용 가능한 카메라가 없습니다.") }
            let input = try AVCaptureDeviceInput(device: camera)
            let output = AVCaptureMetadataOutput()
            session.beginConfiguration()
            guard session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration(); throw LobbyError("QR 카메라를 시작하지 못했습니다.")
            }
            session.addInput(input); session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main); output.metadataObjectTypes = [.qr]
            session.commitConfiguration()
            let layer = AVCaptureVideoPreviewLayer(session: session); layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer); preview = layer; layer.frame = view.bounds
            queue.async { [weak self] in self?.session.startRunning() }
        } catch { deliver(.failure(error)) }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    func stop() { cancelled = true; queue.async { [weak self] in self?.session.stopRunning() } }
    private func deliver(_ result: Result<String, Error>) {
        guard !delivered, !cancelled else { return }; delivered = true; stop(); completion(result)
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        for object in objects {
            if let value = (object as? AVMetadataMachineReadableCodeObject)?.stringValue {
                guard (try? LobbyRegistration.parse(value)) != nil else { continue }
                deliver(.success(value)); return
            }
        }
    }
}
