import SwiftUI
import CoreBluetooth

@main
struct AutoLobbyApp: App {
    @StateObject private var bluetooth = LobbyBluetooth()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(bluetooth) }
    }
}

struct ContentView: View {
    @EnvironmentObject var bluetooth: LobbyBluetooth
    var body: some View {
        NavigationStack {
            Form {
                Section("등록된 로비폰") {
                    if bluetooth.registration.isEmpty {
                        TextField("예: 6,0104,0125,1,UUID", text: $bluetooth.registration)
                            .textInputAutocapitalization(.never)
                        Button("로비폰 저장") { bluetooth.saveRegistration() }
                    } else {
                        Text(bluetooth.registration).font(.caption)
                        Text("한 번 등록하면 앱을 다시 실행해도 유지됩니다.").font(.caption).foregroundStyle(.secondary)
                        Button("등록 변경", role: .destructive) { bluetooth.clearRegistration() }
                    }
                }
                Section("BLE 진단") {
                    Toggle("근접 스캔", isOn: $bluetooth.enabled)
                        .onChange(of: bluetooth.enabled) { _, on in on ? bluetooth.start() : bluetooth.stop() }
                    Text(bluetooth.status)
                    if !bluetooth.targetUUID.isEmpty { Text("QR UUID: \(bluetooth.targetUUID)").font(.caption) }
                    ForEach(bluetooth.discovered, id: \.self) { Text($0).font(.caption.monospaced()) }
                }
            }.navigationTitle("AutoLobby BLE")
        }
    }
}

final class LobbyBluetooth: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let registrationKey = "AutoLobby.registration"
    private let enabledKey = "AutoLobby.autoScanEnabled"

    @Published var registration = ""
    @Published var targetUUID = ""
    @Published var status = "대기 중"
    @Published var discovered: [String] = []
    @Published var enabled = false
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?

    override init() {
        registration = UserDefaults.standard.string(forKey: registrationKey) ?? ""
        enabled = UserDefaults.standard.bool(forKey: enabledKey)
        super.init()
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionRestoreIdentifierKey:"AutoLobbyCentral"])
        applyRegistration()
    }

    func saveRegistration() {
        registration = registration.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(registration, forKey: registrationKey)
        applyRegistration()
        status = targetUUID.isEmpty ? "QR 형식을 확인하세요." : "로비폰 저장 완료"
    }

    func clearRegistration() {
        stop()
        UserDefaults.standard.removeObject(forKey: registrationKey)
        registration = ""
        targetUUID = ""
        enabled = false
        UserDefaults.standard.set(false, forKey: enabledKey)
        status = "등록된 로비폰이 삭제되었습니다."
    }

    func applyRegistration() {
        let parts = registration.split(separator: ",").map(String.init)
        targetUUID = parts.count >= 5 ? parts[4].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    func start() {
        guard !registration.isEmpty else { enabled = false; status = "먼저 로비폰을 등록하세요."; return }
        UserDefaults.standard.set(true, forKey: enabledKey)
        guard central.state == .poweredOn else { status = "Bluetooth 준비 대기 중"; return }
        discovered.removeAll()
        status = "주변 BLE 검색 중…"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey:true])
    }

    func stop() {
        UserDefaults.standard.set(false, forKey: enabledKey)
        central.stopScan()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        status = "스캔 중지"
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn, enabled { start() }
        else if central.state != .poweredOn { status = "Bluetooth 상태: \(central.state.rawValue)" }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String:Any], rssi RSSI: NSNumber) {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map(\.uuidString) ?? []
        let name = p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "(이름 없음)"
        let line = "\(name) | RSSI \(RSSI) | id \(p.identifier.uuidString) | svc \(services.joined(separator: ","))"
        if !discovered.contains(line) { discovered.insert(line, at: 0); if discovered.count > 30 { discovered.removeLast() } }

        let needle = targetUUID.uppercased()
        let matchesService = services.contains { $0.uppercased() == needle }
        let matchesPeripheral = p.identifier.uuidString.uppercased() == needle
        if peripheral == nil && (matchesService || matchesPeripheral) {
            status = "후보 장치 발견 · 연결 중 (RSSI \(RSSI))"
            peripheral = p
            p.delegate = self
            central.stopScan()
            central.connect(p)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        status = "연결됨 · 서비스 조회 중"
        p.discoverServices(nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { status = "서비스 조회 오류: \(error.localizedDescription)"; return }
        let uuids = peripheral.services?.map { $0.uuid.uuidString }.joined(separator: ", ") ?? "(없음)"
        status = "서비스 발견: \(uuids)"
        peripheral.services?.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            let props = c.properties
            let line = "SERVICE \(service.uuid.uuidString) → CHAR \(c.uuid.uuidString) props=\(props.rawValue)"
            if !discovered.contains(line) { discovered.insert(line, at: 0) }
            if props.contains(.read) { peripheral.readValue(for: c) }
            if props.contains(.notify) || props.contains(.indicate) { peripheral.setNotifyValue(true, for: c) }
        }
        status = "Characteristic 진단 완료 · 아래 결과를 캡처하세요"
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let hex = data.map { String(format:"%02X",$0) }.joined()
        let line = "READ \(characteristic.uuid.uuidString): \(hex)"
        if !discovered.contains(line) { discovered.insert(line, at: 0) }
    }
}
