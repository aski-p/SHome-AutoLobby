import Foundation
import SwiftUI
import CoreBluetooth
import CoreLocation
import UIKit

struct LobbyLog: Identifiable, Codable {
    let id: UUID
    let time: Date
    let message: String
}
struct NearbyLobby: Identifiable {
    let peripheral: CBPeripheral
    var id: UUID { peripheral.identifier }
    let name: String
    let rssi: Int
    let seen: Date
    let service: UUID?
}

enum AttemptMode { case manual, automatic, diagnostic }
private final class LobbyAttempt {
    let token = UUID()
    let peripheral: CBPeripheral
    let mode: AttemptMode
    var service: UUID?
    var characteristic: CBCharacteristic?
    var wrote = false
    var waitingWithoutResponse = false
    var rssi: Int
    init(_ p: CBPeripheral, mode: AttemptMode, service: UUID?, rssi: Int) {
        peripheral = p; self.mode = mode; self.service = service; self.rssi = rssi
    }
}

final class LobbyController: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate, CLLocationManagerDelegate {
    static let shared = LobbyController()
    @Published private(set) var registration: LobbyRegistration?
    @Published private(set) var lastResult = ""
    @Published private(set) var status = "등록된 QR을 확인하세요"
    @Published private(set) var bluetoothStatus = "대기"
    @Published private(set) var locationStatus = "미요청"
    @Published private(set) var scanning = false
    @Published private(set) var automatic = false
    @Published private(set) var busy = false
    @Published private(set) var nearby: [NearbyLobby] = []
    @Published private(set) var logs: [LobbyLog] = []
    @Published private(set) var canConfirmPhysicalOpen = false
    @Published private(set) var manuallyVerified = false
    @Published var alert: String?
    @Published var threshold: Double = -74 {
        didSet { UserDefaults.standard.set(threshold, forKey: "AutoLobby.v6.threshold") }
    }
    @Published var oncePerApproach = true {
        didSet { UserDefaults.standard.set(oncePerApproach, forKey: "AutoLobby.v6.once") }
    }
    private var central: CBCentralManager?
    private var location: CLLocationManager?
    private var foreground = true
    private var wantsScan = false
    private var active: LobbyAttempt?
    private var deadline: DispatchWorkItem?
    private var selection: DispatchWorkItem?
    private var tick: Timer?
    private var pendingManualUntil: Date?
    private var diagnosticChars: [CBCharacteristic] = []
    private var candidates: [UUID: NearbyLobby] = [:]
    private var bindings: [String: String] = [:]
    private var blocked: Set<UUID> = []
    private var farSince: [UUID: Date] = [:]
    private var beaconSamples: [UUID: (Int, Date)] = [:]
    private var ranged: Set<UUID> = []
    private var lastRSSILog: [UUID: Date] = [:]
    private var lastSeenService: [UUID: Date] = [:]
    private var nextAllowed = Date.distantPast
    private var autoFailures = 0
    private var restoredNeedsFreshProximity = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let regionPrefix = "AutoLobby.v6."

    private override init() {
        super.init()
        let d = UserDefaults.standard
        if let saved = d.object(forKey: "AutoLobby.v6.nextAllowed") as? Double { nextAllowed = Date(timeIntervalSince1970: saved) }
        if let data = d.data(forKey: "AutoLobby.v6.logs"), let history = try? JSONDecoder().decode([LobbyLog].self, from: data) {
            logs = Array(history.prefix(180))
        }
        if d.object(forKey: "AutoLobby.v6.threshold") != nil {
            threshold = min(-45, max(-85, d.double(forKey: "AutoLobby.v6.threshold")))
        }
        if d.object(forKey: "AutoLobby.v6.once") != nil { oncePerApproach = d.bool(forKey: "AutoLobby.v6.once") }
        bindings = d.dictionary(forKey: "AutoLobby.v6.bindings") as? [String: String] ?? [:]
        blocked = Set((d.stringArray(forKey: "AutoLobby.v6.blocked") ?? []).compactMap(UUID.init(uuidString:)))
        do {
            if let raw = try RegistrationStore.load() {
                registration = try LobbyRegistration.parse(raw)
            } else if let legacy = d.string(forKey: "AutoLobby.registration"), !legacy.isEmpty {
                let parsed = try LobbyRegistration.parse(legacy)
                try RegistrationStore.save(parsed.raw)
                registration = parsed
                d.removeObject(forKey: "AutoLobby.registration")
                log("MIGRATE 기존 저장 QR을 Keychain으로 이동")
            }
            manuallyVerified = registration != nil && d.bool(forKey: "AutoLobby.v6.verified")
            automatic = registration != nil && manuallyVerified && d.bool(forKey: "AutoLobby.v6.auto")
            status = registration == nil ? "QR 등록이 필요합니다" : "QR 준비 완료 · 먼저 수동 문열기 테스트"
        } catch { status = error.localizedDescription }
    }

    func handleLaunch(background: Bool) {
        foreground = !background
        reloadIfNeeded()
        if automatic || background {
            if registration == nil {
                if let raw = try? RegistrationStore.load() { registration = try? LobbyRegistration.parse(raw) }
            }
            if automatic { wantsScan = true; ensureCentral(); configureLocation() }
        }
    }
    func lifecycle(foreground: Bool) {
        self.foreground = foreground
        if foreground {
            reloadIfNeeded()
            tick?.invalidate()
            tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tickNow() }
            updateLocationLabel()
            if automatic { configureLocation() }
        } else {
            tick?.invalidate(); tick = nil
            pendingManualUntil = nil
            if active?.mode != .automatic { finish("화면을 벗어나 수동/진단 작업 중단", failure: false) }
            // Keep registered beacon monitoring/ranging armed in the background.
            // iOS decides when the process may run; this does not create a permanent daemon.
            if automatic {
                wantsScan = true
                configureLocation()
                if let reg = registration {
                    for id in reg.uuids { startRanging(id) }
                }
            } else {
                stopRanging()
                wantsScan = false
            }
        }
        if wantsScan || automatic { scan() } else { central?.stopScan(); scanning = false }
    }
    private func reloadIfNeeded() {
        guard registration == nil else { return }
        if let raw = try? RegistrationStore.load(), let reg = try? LobbyRegistration.parse(raw) {
            registration = reg
            manuallyVerified = UserDefaults.standard.bool(forKey: "AutoLobby.v6.verified")
            automatic = manuallyVerified && UserDefaults.standard.bool(forKey: "AutoLobby.v6.auto")
            if automatic { wantsScan = true; ensureCentral() }
        }
    }
    func saveQR(_ raw: String) {
        do {
            let value = try LobbyRegistration.parse(raw)
            try RegistrationStore.save(value.raw)
            stopAll()
            registration = value
            manuallyVerified = false; canConfirmPhysicalOpen = false
            bindings = [:]; blocked = []; candidates = [:]; nearby = []; beaconSamples = [:]
            UserDefaults.standard.removeObject(forKey: "AutoLobby.registration")
            UserDefaults.standard.set(false, forKey: "AutoLobby.v6.verified")
            persistBindings(); persistBlocked()
            status = "QR 저장 완료 · \(value.uuids.count)개 로비폰"
            log("QR_VALID UUID \(value.uuids.count)개 · 인증정보 로그 제외")
        } catch { alert = error.localizedDescription }
    }
    func deleteQR() {
        do {
            try RegistrationStore.delete(); stopAll()
            registration = nil; manuallyVerified = false; canConfirmPhysicalOpen = false
            bindings = [:]; blocked = []; candidates = [:]; nearby = []; beaconSamples = [:]
            UserDefaults.standard.removeObject(forKey: "AutoLobby.registration")
            UserDefaults.standard.set(false, forKey: "AutoLobby.v6.verified")
            persistBindings(); persistBlocked(); status = "등록 삭제 완료"
        } catch { alert = error.localizedDescription }
    }
    func startScan() {
        guard registration != nil else { alert = "먼저 유효한 등록 QR을 저장하세요."; return }
        wantsScan = true; ensureCentral(); scan()
    }
    func stopAll() {
        automatic = false; UserDefaults.standard.set(false, forKey: "AutoLobby.v6.auto")
        wantsScan = false; pendingManualUntil = nil
        selection?.cancel(); selection = nil
        central?.stopScan(); scanning = false
        stopRanging()
        if let location = location {
            for r in location.monitoredRegions where r.identifier.hasPrefix(regionPrefix) { location.stopMonitoring(for: r) }
        }
        finish("중지", failure: false)
    }
    func setAutomatic(_ enabled: Bool) {
        guard !enabled || (registration != nil && manuallyVerified) else {
            alert = "먼저 수동 문열기 후 실제 개방을 확인하세요."; return
        }
        if !enabled { stopAll(); return }
        automatic = true; autoFailures = 0; wantsScan = true
        UserDefaults.standard.set(true, forKey: "AutoLobby.v6.auto")
        ensureCentral(); configureLocation(); scan()
        status = "자동 감지 켜짐 · RSSI \(Int(threshold)) dBm 이상"
        log("AUTO_ON threshold=\(Int(threshold)) cooldown=6s once=\(oncePerApproach)")
    }
    func openNearest() {
        guard foreground else { return }
        guard !busy else { alert = "현재 연결 작업을 먼저 완료하거나 중지하세요."; return }
        guard Date() >= nextAllowed else { alert = "이전 요청 후 6초가 지나면 다시 시도하세요."; return }
        canConfirmPhysicalOpen = false
        pendingManualUntil = Date().addingTimeInterval(12)
        startScan(); chooseCandidate()
    }
    func open(_ id: UUID, diagnostic: Bool = false) {
        guard foreground, let c = candidates[id], Date().timeIntervalSince(c.seen) < 6 else {
            alert = "대상이 오래되었습니다. 다시 검색하세요."; return
        }
        if diagnostic { setAutomatic(false); wantsScan = true }
        begin(c, mode: diagnostic ? .diagnostic : .manual)
    }
    func confirmPhysicalOpen() {
        guard canConfirmPhysicalOpen else { return }
        manuallyVerified = true; canConfirmPhysicalOpen = false
        UserDefaults.standard.set(true, forKey: "AutoLobby.v6.verified")
        status = "실제 문 개방을 사용자 확인 · 자동 모드를 켤 수 있습니다"
        log("PHYSICAL_OPEN 사용자 수동 확인")
    }
    func requestLocationPermission() {
        ensureLocation()
        guard let l = location else { return }
        switch l.authorizationStatus {
        case .notDetermined: l.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: l.requestAlwaysAuthorization()
        case .denied, .restricted: openSettings()
        default: configureLocation()
        }
    }
    func openSettings() { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
    func readAgain() {
        guard let a = active, a.mode == .diagnostic else { alert = "먼저 대상의 진단 버튼을 누르세요."; return }
        for c in diagnosticChars where c.properties.contains(.read) { a.peripheral.readValue(for: c) }
        log("DIAG_READ 값의 내용 대신 길이와 오류만 기록")
    }
    func clearLogs() { logs = []; UserDefaults.standard.removeObject(forKey: "AutoLobby.v6.logs") }
    var exportLog: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "6.0"
        let f = ISO8601DateFormatter()
        return "AutoLobby \(version) / iOS \(UIDevice.current.systemVersion)\n상태: \(status)\nBluetooth: \(bluetoothStatus) / 위치: \(locationStatus)\n임계값: \(Int(threshold)) / 자동: \(automatic)\nQR 원문·동호수·비밀번호·전송 데이터 제외\n\n" + logs.reversed().map { "\(f.string(from: $0.time)) \($0.message)" }.joined(separator: "\n")
    }
    private func log(_ text: String) {
        logs.insert(LobbyLog(id: UUID(), time: Date(), message: text), at: 0)
        if logs.count > 180 { logs.removeLast(logs.count - 180) }
        if let data = try? JSONEncoder().encode(logs) { UserDefaults.standard.set(data, forKey: "AutoLobby.v6.logs") }
    }
    private func errorText(_ error: Error?) -> String {
        guard let e = error as NSError? else { return "none" }
        return "\(e.domain) code=\(e.code)"
    }
    private func persistBindings() { UserDefaults.standard.set(bindings, forKey: "AutoLobby.v6.bindings") }
    private func persistBlocked() { UserDefaults.standard.set(blocked.map(\.uuidString), forKey: "AutoLobby.v6.blocked") }
    private func ensureCentral() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main, options: [
                CBCentralManagerOptionRestoreIdentifierKey: "com.aski.autolobby.central.v6",
                CBCentralManagerOptionShowPowerAlertKey: true])
        }
    }
    private func scan() {
        guard let c = central, c.state == .poweredOn, registration != nil, wantsScan || automatic, active == nil else { return }
        c.stopScan()
        // Service-filtered scans are eligible for CoreBluetooth background discovery.
        // Foreground keeps broad discovery so an unbound SDSLobby can be paired once.
        let services = foreground ? nil : registration?.uuids.map { CBUUID(nsuuid: $0) }
        c.scanForPeripherals(withServices: services, options: [CBCentralManagerScanOptionAllowDuplicatesKey: foreground])
        scanning = true
        if pendingManualUntil != nil { status = "수동 요청 · 등록 로비폰 검색 중" }
        else { status = automatic ? "자동 근접 감지 중" : "주변 로비폰 검색 중" }
    }
    private func tickNow() {
        let now = Date()
        candidates = candidates.filter { now.timeIntervalSince($0.value.seen) < 6 }
        nearby = candidates.values.sorted { $0.rssi > $1.rssi }
        if let until = pendingManualUntil, now > until {
            pendingManualUntil = nil; status = "수동 검색 시간 초과 · 로비폰 앞에서 다시 시도하세요"
            log("MANUAL_SCAN_TIMEOUT")
        }
        chooseCandidate()
    }
    private func scheduleSelection() {
        guard selection == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.selection = nil; self?.chooseCandidate() }
        selection = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
    private func chooseCandidate() {
        guard active == nil, Date() >= nextAllowed else { return }
        let now = Date()
        let fresh = candidates.values.filter { now.timeIntervalSince($0.seen) < 3 && $0.rssi >= -90 && $0.peripheral.state == .disconnected }
            .sorted { $0.rssi > $1.rssi }
        if let until = pendingManualUntil, until > now, foreground, let c = fresh.first {
            pendingManualUntil = nil; begin(c, mode: .manual); return
        }
        for c in fresh {
            guard let service = c.service else { continue }
            if LobbyProtocol.shouldOpen(rssi: c.rssi, threshold: Int(threshold), enabled: automatic,
                busy: busy, blocked: oncePerApproach && blocked.contains(service), now: now, nextAllowed: nextAllowed) {
                begin(c, mode: .automatic); return
            }
        }
    }
    private func begin(_ candidate: NearbyLobby, mode: AttemptMode) {
        guard let c = central, c.state == .poweredOn, registration != nil, active == nil,
              candidate.peripheral.state == .disconnected else { return }
        guard mode == .diagnostic || Date() >= nextAllowed else { status = "요청 간격 6초 대기"; return }
        if mode == .automatic && !automatic { return }
        if mode != .automatic && !foreground { return }
        pendingManualUntil = nil; canConfirmPhysicalOpen = false
        let a = LobbyAttempt(candidate.peripheral, mode: mode, service: candidate.service, rssi: candidate.rssi)
        active = a; busy = true; diagnosticChars = []
        c.stopScan(); scanning = false
        candidate.peripheral.delegate = self
        nextAllowed = Date().addingTimeInterval(6)
        UserDefaults.standard.set(nextAllowed.timeIntervalSince1970, forKey: "AutoLobby.v6.nextAllowed")
        status = "BLE 연결 중"
        log("CONNECT mode=\(mode) id=\(candidate.id.uuidString.prefix(8)) rssi=\(candidate.rssi)")
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AutoLobby transaction") { [weak self] in
            self?.finish("iOS 백그라운드 작업 만료", failure: true)
        }
        let token = a.token
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.active?.token == token else { return }
            self.finish("BLE 처리 5.5초 초과", failure: true)
        }
        deadline = timeout; DispatchQueue.main.asyncAfter(deadline: .now() + 5.5, execute: timeout)
        c.connect(candidate.peripheral, options: nil)
    }
    private func finish(_ message: String, failure: Bool) {
        let previous = active
        active = nil; busy = false
        deadline?.cancel(); deadline = nil
        diagnosticChars = []
        if let a = previous { central?.cancelPeripheralConnection(a.peripheral); log("END \(message)") }
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
        status = message
        if previous != nil { lastResult = message }
        if previous?.mode == .automatic && failure {
            autoFailures += 1
            if autoFailures >= 3 {
                automatic = false; UserDefaults.standard.set(false, forKey: "AutoLobby.v6.auto")
                wantsScan = false; central?.stopScan(); scanning = false; stopRanging()
                if let l = location { for r in l.monitoredRegions where r.identifier.hasPrefix(regionPrefix) { l.stopMonitoring(for: r) } }
                status = "자동 요청 3회 오류로 중지 · QR/로그를 확인하세요"
                log("AUTO_PAUSED 3 consecutive failures")
            }
        }
        if wantsScan || automatic {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scan() }
        }
    }
    private func allowAfterDeparture(service: UUID, rssi: Int) {
        guard blocked.contains(service) else { return }
        if rssi < -85 {
            if farSince[service] == nil { farSince[service] = Date() }
            if let since = farSince[service], Date().timeIntervalSince(since) >= 4 {
                blocked.remove(service); farSince[service] = nil; persistBlocked(); log("REARM 신호 이탈 확인")
            }
        } else { farSince[service] = nil }
    }

    // Every callback verifies the currently active peripheral.
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: bluetoothStatus = "켜짐"; scan()
        case .poweredOff: bluetoothStatus = "꺼짐"; scanning = false; finish("Bluetooth를 켜세요", failure: false)
        case .unauthorized: bluetoothStatus = "권한 없음"; scanning = false; finish("설정에서 Bluetooth 접근 허용", failure: false)
        case .unsupported: bluetoothStatus = "미지원"
        default: bluetoothStatus = "준비 중"
        }
        log("BT_STATE \(c.state.rawValue)")
    }
    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        // Never replay an interrupted write or manual command after restoration.
        for p in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] {
            p.delegate = self; c.cancelPeripheralConnection(p)
        }
        restoredNeedsFreshProximity = true
        log("RESTORED 이전 쓰기 재전송 금지 · 새 근접 신호 필요")
        wantsScan = false
    }
    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard let reg = registration, LobbyProtocol.validRSSI(rssi.intValue), active == nil else { return }
        if let connectable = advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber, !connectable.boolValue { return }
        let name = p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "로비폰"
        var services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        services += advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
        let advertised = reg.uuids.first { id in services.contains(CBUUID(nsuuid: id)) }
        let bound = bindings[p.identifier.uuidString].flatMap(UUID.init(uuidString:)).flatMap { reg.uuids.contains($0) ? $0 : nil }
        let service = advertised ?? bound
        guard service != nil || (foreground && name.lowercased().contains("sdslobby")) else { return }
        if let service = service {
            // BLE rediscovery after a meaningful absence is itself a fresh approach signal.
            // This avoids depending solely on CoreLocation region-enter delivery.
            let previous = lastSeenService[service]
            lastSeenService[service] = Date()
            if let previous, Date().timeIntervalSince(previous) >= 45 {
                if blocked.remove(service) != nil { persistBlocked() }
                farSince[service] = nil
                restoredNeedsFreshProximity = false
                log("REARM BLE 재발견 · 45초 이상 신호 공백")
            }
            allowAfterDeparture(service: service, rssi: rssi.intValue)
        }
        let candidate = NearbyLobby(peripheral: p, name: name, rssi: rssi.intValue, seen: Date(), service: service)
        candidates[p.identifier] = candidate
        nearby = candidates.values.filter { Date().timeIntervalSince($0.seen) < 6 }.sorted { $0.rssi > $1.rssi }
        if Date().timeIntervalSince(lastRSSILog[p.identifier] ?? .distantPast) >= 4 {
            lastRSSILog[p.identifier] = Date()
            log("FOUND id=\(p.identifier.uuidString.prefix(8)) rssi=\(rssi) registered=\(service != nil)")
        }
        scheduleSelection()
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard let a = active, a.peripheral.identifier == p.identifier else { c.cancelPeripheralConnection(p); return }
        log("CONNECTED · 현재 RSSI 재확인")
        status = "현재 신호 확인"
        if a.mode == .automatic { p.readRSSI() } else { discoverRegisteredServices(p) }
    }
    func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard let a = active, a.peripheral.identifier == p.identifier, a.mode == .automatic else { return }
        guard error == nil, automatic, LobbyProtocol.validRSSI(RSSI.intValue), RSSI.intValue >= Int(threshold) else {
            log("RSSI_GATE rssi=\(RSSI) error=\(errorText(error))")
            finish("근접 조건 미충족 · 인증 전송 안 함", failure: false); return
        }
        a.rssi = RSSI.intValue; discoverRegisteredServices(p)
    }
    private func discoverRegisteredServices(_ p: CBPeripheral) {
        guard let reg = registration, let a = active, a.peripheral.identifier == p.identifier else { return }
        status = "등록 서비스 확인"
        p.discoverServices(a.mode == .diagnostic ? nil : reg.uuids.map { CBUUID(nsuuid: $0) })
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard active?.peripheral.identifier == p.identifier else { return }
        log("CONNECT_ERROR \(errorText(error))"); finish("BLE 연결 실패", failure: true)
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        log("DISCONNECTED id=\(p.identifier.uuidString.prefix(8)) \(errorText(error))")
        if active?.peripheral.identifier == p.identifier { finish("로비폰 연결 종료", failure: true) }
        else if wantsScan || automatic { scan() }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let a = active, a.peripheral.identifier == p.identifier, let reg = registration else { return }
        guard error == nil else { log("SERVICE_ERROR \(errorText(error))"); finish("서비스 확인 실패", failure: true); return }
        let services = p.services ?? []
        for s in services { log("SERVICE \(s.uuid.uuidString) registered=\(reg.uuids.contains { CBUUID(nsuuid: $0) == s.uuid })") }
        let allowed = services.filter { s in reg.uuids.contains { CBUUID(nsuuid: $0) == s.uuid } }
        let chosen = a.service.flatMap { id in allowed.first { $0.uuid == CBUUID(nsuuid: id) } } ?? (a.service == nil ? allowed.first : nil)
        guard let service = chosen, let id = UUID(uuidString: service.uuid.uuidString) else {
            finish("등록 UUID와 서비스 불일치 · 전송 차단", failure: true); return
        }
        a.service = id
        status = "인증 특성 확인"
        p.discoverCharacteristics(a.mode == .diagnostic ? nil : [CBUUID(string: LobbyProtocol.characteristic)], for: service)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let a = active, a.peripheral.identifier == p.identifier,
              let id = a.service, service.uuid == CBUUID(nsuuid: id) else { return }
        guard error == nil else { log("CHAR_ERROR \(errorText(error))"); finish("특성 확인 실패", failure: true); return }
        let chars = service.characteristics ?? []
        for ch in chars {
            log("CHAR \(ch.uuid.uuidString) props=\(ch.properties.rawValue) write=\(ch.properties.contains(.write)) noRsp=\(ch.properties.contains(.writeWithoutResponse))")
        }
        guard let ch = chars.first(where: { $0.uuid == CBUUID(string: LobbyProtocol.characteristic) }) else {
            finish("원본 앱의 인증 특성이 없음 · 전송 차단", failure: true); return
        }
        guard ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse) else {
            finish("인증 특성 쓰기 미지원", failure: true); return
        }
        a.characteristic = ch
        if a.mode != .automatic {
            bindings[p.identifier.uuidString] = id.uuidString; persistBindings()
            log("BIND 등록 서비스와 인증 특성 일치 확인")
        }
        if a.mode == .diagnostic {
            diagnosticChars = chars
            for item in chars {
                if item.properties.contains(.read) { p.readValue(for: item) }
                if item.properties.contains(.notify) || item.properties.contains(.indicate) { p.setNotifyValue(true, for: item) }
                p.discoverDescriptors(for: item)
            }
            status = "진단 연결 · 인증 데이터 전송 안 함"
            deadline?.cancel()
            let token = a.token
            let timeout = DispatchWorkItem { [weak self] in
                guard self?.active?.token == token else { return }; self?.finish("진단 30초 종료", failure: false)
            }
            deadline = timeout; DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
        } else { writeAuthentication(p) }
    }
    private func writeAuthentication(_ p: CBPeripheral) {
        guard let a = active, a.peripheral.identifier == p.identifier, !a.wrote,
              let ch = a.characteristic, let id = a.service, let reg = registration,
              reg.uuids.contains(id), a.mode != .diagnostic else { return }
        guard (a.mode == .manual && foreground) || (a.mode == .automatic && automatic) else {
            finish("요청 취소됨 · 전송 차단", failure: false); return
        }
        if a.mode == .automatic && oncePerApproach && blocked.contains(id) {
            finish("재접근 대기 · 반복 전송 차단", failure: false); return
        }
        do {
            let data = try LobbyProtocol.encrypt(reg.authenticationText)
            let type: CBCharacteristicWriteType = ch.properties.contains(.write) ? .withResponse : .withoutResponse
            let maxLength = p.maximumWriteValueLength(for: type)
            guard data.count <= maxLength else {
                finish("전송 허용 길이 부족 (\(data.count)/\(maxLength)) · 임의 분할 안 함", failure: true); return
            }
            if type == .withoutResponse && !p.canSendWriteWithoutResponse { a.waitingWithoutResponse = true; return }
            a.waitingWithoutResponse = false; a.wrote = true
            blocked.insert(id); persistBlocked()
            status = "암호화한 인증 요청 전송 중"
            log("AUTH_WRITE bytes=\(data.count) max=\(maxLength) mode=\(type == .withResponse ? "withResponse" : "withoutResponse") content=OMITTED")
            p.writeValue(data, for: ch, type: type)
            if type == .withoutResponse {
                let token = a.token
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    guard let self = self, self.active?.token == token else { return }
                    self.canConfirmPhysicalOpen = false
                    if a.mode == .manual {
                        self.manuallyVerified = true
                        UserDefaults.standard.set(true, forKey: "AutoLobby.v6.verified")
                        self.log("MANUAL_VERIFIED 응답 없는 쓰기 전달로 자동 문열림 토글 활성화")
                    }
                    self.autoFailures = 0
                    self.log("WRITE_QUEUED 응답 없는 쓰기 · 문 개방 미확인")
                    self.finish("요청 전달 · 응답 없는 쓰기이므로 현장에서 개방 확인", failure: false)
                }
            }
        } catch { finish("인증 데이터 생성 실패", failure: true) }
    }
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        guard active?.peripheral.identifier == p.identifier, active?.waitingWithoutResponse == true else { return }
        writeAuthentication(p)
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let a = active, a.peripheral.identifier == p.identifier, a.wrote,
              characteristic.uuid == CBUUID(string: LobbyProtocol.characteristic) else { return }
        if let error = error {
            let ns = error as NSError
            if ns.domain == CBATTErrorDomain && ns.code == 2 {
                autoFailures = 0
                if a.mode == .manual {
                    manuallyVerified = true
                    canConfirmPhysicalOpen = false
                    UserDefaults.standard.set(true, forKey: "AutoLobby.v6.verified")
                    log("MANUAL_VERIFIED sHome ATT code=2 after auth write · 자동 토글 활성화")
                    finish("수동 인증 전송 완료 · 자동 문열림을 켤 수 있습니다", failure: false)
                } else if a.mode == .automatic {
                    log("AUTO_AUTH_OK sHome ATT code=2 after auth write · 실패 카운트 제외")
                    finish("자동 인증 전송 완료", failure: false)
                } else {
                    finish("진단 연결 종료", failure: false)
                }
                return
            }
            log("WRITE_ERROR \(errorText(error))")
            finish("인증 쓰기 실패 · QR와 오류 로그 확인", failure: true)
        } else {
            autoFailures = 0; canConfirmPhysicalOpen = false
            if a.mode == .manual {
                manuallyVerified = true
                UserDefaults.standard.set(true, forKey: "AutoLobby.v6.verified")
                log("MANUAL_VERIFIED GATT 쓰기 성공으로 자동 문열림 토글 활성화")
            }
            log("WRITE_ACK GATT 쓰기 성공 · 실제 문 개방은 미확인")
            finish("인증 요청 쓰기 성공 · 실제 문이 열렸는지 확인하세요", failure: false)
        }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard active?.peripheral.identifier == p.identifier, active?.mode == .diagnostic else { return }
        log("DIAG_VALUE \(characteristic.uuid.uuidString) bytes=\(characteristic.value?.count ?? 0) error=\(errorText(error)) content=OMITTED")
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard active?.peripheral.identifier == p.identifier, active?.mode == .diagnostic else { return }
        log("DIAG_NOTIFY \(characteristic.uuid.uuidString) active=\(characteristic.isNotifying) error=\(errorText(error))")
    }
    func peripheral(_ p: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        guard active?.peripheral.identifier == p.identifier, active?.mode == .diagnostic else { return }
        for d in characteristic.descriptors ?? [] { log("DIAG_DESCRIPTOR \(d.uuid.uuidString)"); p.readValue(for: d) }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: Error?) {
        guard active?.peripheral.identifier == p.identifier, active?.mode == .diagnostic else { return }
        log("DIAG_DESCRIPTOR_READ \(descriptor.uuid.uuidString) error=\(errorText(error)) content=OMITTED")
    }

    // Never equate CLBeacon.uuid with CBPeripheral.identifier.
    private func ensureLocation() {
        if location == nil { let l = CLLocationManager(); l.delegate = self; location = l }
        updateLocationLabel()
    }
    private func updateLocationLabel() {
        let auth = location?.authorizationStatus ?? CLLocationManager().authorizationStatus
        switch auth {
        case .authorizedAlways: locationStatus = "항상 허용"
        case .authorizedWhenInUse: locationStatus = "사용 중 허용 · 백그라운드는 항상 허용 필요"
        case .notDetermined: locationStatus = "미요청"
        default: locationStatus = "권한 없음"
        }
        if UIApplication.shared.backgroundRefreshStatus != .available { locationStatus += " · 백그라운드 앱 새로고침 제한" }
    }
    private func configureLocation() {
        ensureLocation()
        guard automatic, let reg = registration, let l = location else { return }
        if l.authorizationStatus == .notDetermined {
            if foreground { l.requestWhenInUseAuthorization() }; return
        }
        guard l.authorizationStatus == .authorizedAlways || l.authorizationStatus == .authorizedWhenInUse else { return }
        guard CLLocationManager.isMonitoringAvailable(for: CLBeaconRegion.self) else { log("BEACON_MONITORING_UNAVAILABLE"); return }
        for id in reg.uuids {
            let region = CLBeaconRegion(uuid: id, identifier: regionPrefix + id.uuidString)
            region.notifyOnEntry = true; region.notifyOnExit = true; region.notifyEntryStateOnDisplay = true
            l.startMonitoring(for: region); l.requestState(for: region)
            if foreground { startRanging(id) }
        }
    }
    private func startRanging(_ id: UUID) {
        guard automatic, CLLocationManager.isRangingAvailable(), !ranged.contains(id) else { return }
        ranged.insert(id); location?.startRangingBeacons(satisfying: CLBeaconIdentityConstraint(uuid: id))

    }
    private func stopRanging() {
        for id in ranged { location?.stopRangingBeacons(satisfying: CLBeaconIdentityConstraint(uuid: id)) }
        ranged = []
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateLocationLabel()
        if automatic { configureLocation() }
    }
    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        guard automatic, let r = region as? CLBeaconRegion, registration?.uuids.contains(r.uuid) == true else { return }
        log("BEACON_ENTER 등록 영역")
        // A region-entry callback is a fresh proximity event. After restoration, use it to
        // re-arm discovery, but never replay a stale write/connection from restored state.
        restoredNeedsFreshProximity = false
        wantsScan = true
        ensureCentral()
        if let c = central, c.state == .poweredOn {
            c.stopScan()
            c.scanForPeripherals(withServices: [CBUUID(nsuuid: r.uuid)], options: nil)
            scanning = true
            status = "새 근접 신호 · 등록 로비폰 재검색 중"
            log("RESTORE_REARM fresh BEACON_ENTER · service-filter scan")
        }
        startRanging(r.uuid)
    }
    func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        guard automatic, let r = region as? CLBeaconRegion, registration?.uuids.contains(r.uuid) == true else { return }
        if state == .inside { startRanging(r.uuid) }
        else if state == .outside { rearmRegion(r.uuid) }
    }
    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard let r = region as? CLBeaconRegion, region.identifier.hasPrefix(regionPrefix) else { return }
        rearmRegion(r.uuid)
        location?.stopRangingBeacons(satisfying: CLBeaconIdentityConstraint(uuid: r.uuid)); ranged.remove(r.uuid)
    }
    private func rearmRegion(_ id: UUID) {
        beaconSamples[id] = nil; farSince[id] = nil; lastSeenService[id] = nil
        if blocked.remove(id) != nil { persistBlocked(); log("REARM 비콘 영역 이탈") }
    }
    func locationManager(_ manager: CLLocationManager, didRange beacons: [CLBeacon], satisfying constraint: CLBeaconIdentityConstraint) {
        guard automatic, let reg = registration else { return }
        let valid = beacons.filter { reg.uuids.contains($0.uuid) && LobbyProtocol.validRSSI($0.rssi) }.sorted { $0.rssi > $1.rssi }
        for beacon in valid {
            let old = beaconSamples[beacon.uuid]
            beaconSamples[beacon.uuid] = (beacon.rssi, Date())
            if let old, Date().timeIntervalSince(old.1) >= 45 {
                if blocked.remove(beacon.uuid) != nil { persistBlocked() }
                farSince[beacon.uuid] = nil
                restoredNeedsFreshProximity = false
                log("REARM 비콘 재발견 · 45초 이상 신호 공백")
            }
            allowAfterDeparture(service: beacon.uuid, rssi: beacon.rssi)
        }
        // A location wake-up may arrive before CoreBluetooth reports a fresh discovery.
        // Re-arm the service-filtered BLE scan whenever a registered beacon is ranged.
        if !valid.isEmpty {
            if restoredNeedsFreshProximity {
                restoredNeedsFreshProximity = false
                log("RESTORE_REARM fresh ranging · service-filter scan")
            }
            wantsScan = true; ensureCentral()
            if let c = central, c.state == .poweredOn, let id = valid.first?.uuid {
                c.stopScan(); c.scanForPeripherals(withServices: [CBUUID(nsuuid: id)], options: nil); scanning = true
            } else { scan() }
        }
        guard active == nil, let beacon = valid.first,
              LobbyProtocol.shouldOpen(rssi: beacon.rssi, threshold: Int(threshold), enabled: automatic, busy: busy,
                    blocked: oncePerApproach && blocked.contains(beacon.uuid), now: Date(), nextAllowed: nextAllowed),
              let c = central, c.state == .poweredOn else { return }
        let ids = bindings.filter { $0.value.uppercased() == beacon.uuid.uuidString.uppercased() }.compactMap { UUID(uuidString: $0.key) }
        for p in c.retrievePeripherals(withIdentifiers: ids) where p.state == .disconnected {
            begin(NearbyLobby(peripheral: p, name: "등록 로비폰", rssi: beacon.rssi, seen: Date(), service: beacon.uuid), mode: .automatic)
            break
        }
    }
    func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        log("BEACON_MONITOR_ERROR \(errorText(error))")
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { log("LOCATION_ERROR \(errorText(error))") }
}
