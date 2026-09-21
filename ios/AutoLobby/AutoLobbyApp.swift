import SwiftUI
import CoreBluetooth

@main
struct AutoLobbyApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ContentView: View {
    @StateObject private var bluetooth = LobbyBluetooth()
    var body: some View {
        NavigationStack {
            Form {
                Section("등록된 로비폰") {
                    TextField("예: 6,0104,0125,1,UUID", text: $bluetooth.registration)
                        .textInputAutocapitalization(.never)
                    Button("로비폰 저장") { bluetooth.saveRegistration() }
                    if !bluetooth.targetUUID.isEmpty {
                        Text("저장됨: \(bluetooth.targetUUID)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("BLE 진단") {
                    Toggle("근접 스캔", isOn: $bluetooth.enabled)
                        .onChange(of: bluetooth.enabled) { _, on in on ? bluetooth.start() : bluetooth.stop() }
                    Text(bluetooth.status)
                    ForEach(bluetooth.discovered, id: \.self) { Text($0).font(.caption.monospaced()) }
                }
            }
            .navigationTitle("AutoLobby BLE")
        }
    }
}

final class LobbyBluetooth: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let registrationKey = "AutoLobby.registration"
    @Published var registration: String
    @Published var targetUUID = ""
    @Published var status = "앱 정상 실행 · 스캔을 켜세요"
    @Published var discovered: [String] = []
    @Published var enabled = false
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?

    override init() {
        self.registration = UserDefaults.standard.string(forKey: registrationKey) ?? ""
        super.init()
        parseRegistration()
    }

    private func ensureCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func saveRegistration() {
        registration = registration.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(registration, forKey: registrationKey)
        parseRegistration()
        status = targetUUID.isEmpty ? "QR 형식을 확인하세요." : "로비폰 저장 완료"
    }

    private func parseRegistration() {
        let parts = registration.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        targetUUID = parts.count >= 5 ? parts[4].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    func start() {
        guard !registration.isEmpty else { enabled=false; status="먼저 로비폰을 등록하세요."; return }
        ensureCentral()
        guard let central else { return }
        guard central.state == .poweredOn else { status="Bluetooth 권한/전원 준비 중…"; return }
        discovered.removeAll()
        status="주변 BLE 검색 중…"
        central.scanForPeripherals(withServices:nil, options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
    }

    func stop() {
        central?.stopScan()
        if let p=peripheral { central?.cancelPeripheralConnection(p) }
        peripheral=nil
        status="스캔 중지"
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            status="Bluetooth 준비 완료"
            if enabled { start() }
        case .unauthorized: status="Bluetooth 권한을 허용해주세요."
        case .poweredOff: status="Bluetooth를 켜주세요."
        default: status="Bluetooth 준비 중…"
        }
    }

    func centralManager(_ central:CBCentralManager,didDiscover p:CBPeripheral,advertisementData:[String:Any],rssi RSSI:NSNumber) {
        let services=(advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map(\.uuidString) ?? []
        let name=p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "(이름 없음)"
        let line="\(name) | RSSI \(RSSI) | id \(p.identifier.uuidString) | svc \(services.joined(separator:","))"
        if !discovered.contains(line) { discovered.insert(line,at:0); if discovered.count>40 { discovered.removeLast() } }
        let needle=targetUUID.uppercased()
        guard !needle.isEmpty else { return }
        if peripheral == nil && (services.contains{$0.uppercased()==needle} || p.identifier.uuidString.uppercased()==needle) {
            peripheral=p; p.delegate=self; status="후보 장치 발견 · 연결 중"; central.stopScan(); central.connect(p)
        }
    }

    func centralManager(_ central:CBCentralManager,didConnect p:CBPeripheral) {
        status="연결됨 · 서비스 조회 중"; p.discoverServices(nil)
    }

    func peripheral(_ peripheral:CBPeripheral,didDiscoverServices error:Error?) {
        if let error { status="서비스 오류: \(error.localizedDescription)"; return }
        peripheral.services?.forEach{ peripheral.discoverCharacteristics(nil,for:$0) }
        status="서비스 발견 · characteristic 조회 중"
    }

    func peripheral(_ peripheral:CBPeripheral,didDiscoverCharacteristicsFor service:CBService,error:Error?) {
        for c in service.characteristics ?? [] {
            let line="SERVICE \(service.uuid.uuidString) → CHAR \(c.uuid.uuidString) props=\(c.properties.rawValue)"
            if !discovered.contains(line) { discovered.insert(line,at:0) }
            if c.properties.contains(.read) { peripheral.readValue(for:c) }\n            peripheral.discoverDescriptors(for: c)
        }
        status="BLE 진단 완료 · 결과를 캡처하세요"
    }

    func peripheral(_ peripheral:CBPeripheral,didDiscoverDescriptorsFor characteristic:CBCharacteristic,error:Error?) {\n        for d in characteristic.descriptors ?? [] {\n            let line="DESC \\(characteristic.uuid.uuidString) → \\(d.uuid.uuidString)"\n            if !discovered.contains(line) { discovered.insert(line,at:0) }\n            peripheral.readValue(for:d)\n        }\n    }\n\n    func peripheral(_ peripheral:CBPeripheral,didUpdateValueFor descriptor:CBDescriptor,error:Error?) {\n        let value = descriptor.value.map { String(describing:$0) } ?? "nil"\n        discovered.insert("DESC READ \\(descriptor.uuid.uuidString): \\(value)",at:0)\n    }\n\n    func peripheral(_ peripheral:CBPeripheral,didUpdateValueFor characteristic:CBCharacteristic,error:Error?) {
        guard let data=characteristic.value else{return}
        let hex=data.map{String(format:"%02X",$0)}.joined()
        discovered.insert("READ \(characteristic.uuid.uuidString): \(hex)",at:0)
    }
}
