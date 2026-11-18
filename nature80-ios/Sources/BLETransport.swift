import Foundation
import Combine
@preconcurrency import CoreBluetooth

struct DiscoveredReceiver: Identifiable {
    let id: UUID
    let name: String
}

// All callbacks and state are serialized on CoreBluetooth's explicitly selected main queue.
// No central manager is created until the user taps Scan.
@MainActor
final class BLETransport: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let serviceID = CBUUID(string: "9ee10001-7c90-4f43-b8f6-31ed8c6a0001")
    static let rxID = CBUUID(string: "9ee10002-7c90-4f43-b8f6-31ed8c6a0001")
    static let txID = CBUUID(string: "9ee10003-7c90-4f43-b8f6-31ed8c6a0001")

    @Published private(set) var devices: [DiscoveredReceiver] = []
    @Published private(set) var status = "연결 안 됨 · 앱 전용 수신 장치가 필요합니다"
    @Published private(set) var isReady = false
    @Published private(set) var isScanning = false
    var onStop: ((String) -> Void)?
    var onComplete: ((Acknowledgement) -> Void)?

    private var central: CBCentralManager?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var tx: CBCharacteristic?
    private var scanRequest = BLEScanRequest()
    private var sceneActive = true
    private var decoder = FrameDecoder()
    private var setupTimeout: Task<Void, Never>?
    private var setupWindow = BLESetupWindow()
    private var pending: Pending?

    private final class Pending {
        let id: UUID
        let request: BLEFrame
        let states: Set<ReceiverState>
        let nextSequence: UInt16?
        let continuation: CheckedContinuation<Acknowledgement, Error>
        var fragments: [Data]
        var written = 0
        var ack: Acknowledgement?
        var timeout: Task<Void, Never>?
        init(id: UUID, request: BLEFrame, states: Set<ReceiverState>, nextSequence: UInt16?,
             fragments: [Data], continuation: CheckedContinuation<Acknowledgement, Error>) {
            self.id = id
            self.request = request
            self.states = states
            self.nextSequence = nextSequence
            self.fragments = fragments
            self.continuation = continuation
        }
    }

    var hasPendingExchange: Bool { pending != nil }
    var isPreparingConnection: Bool { peripheral != nil && !isReady && setupWindow.attempt != nil }
    var isAwaitingFirstScanAuthorization: Bool { scanRequest.awaitingFirstAuthorization }
    var pendingRequest: BLEFrame? { pending?.request }

    func setSceneActive(_ active: Bool) {
        sceneActive = active
        if active { startScanIfReady() }
    }

    func scan() {
        guard sceneActive, peripheral == nil, !isScanning, scanRequest == .idle else { return }
        devices = []
        discovered = [:]
        scanRequest.begin(needsAuthorization: CBManager.authorization == .notDetermined)
        if let central {
            centralManagerDidUpdateState(central)
        } else {
            status = "블루투스 사용 가능 여부를 확인하고 있습니다…"
            central = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
    }

    private func startScanIfReady() {
        guard let central, scanRequest.takeIfReady(sceneActive: sceneActive, poweredOn: central.state == .poweredOn,
                                                  authorized: CBManager.authorization == .allowedAlways) else { return }
        isScanning = true
        status = "앱 전용 수신 장치를 찾고 있습니다…"
        // Never scan HID services, retrieve a known Nature80, or connect by product name.
        central.scanForPeripherals(withServices: [Self.serviceID],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        setupTimeout?.cancel()
        setupTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(BLESetupPolicy.scanSeconds)) } catch { return }
            guard let self, self.isScanning else { return }
            self.central?.stopScan()
            self.isScanning = false
            self.status = "검색을 마쳤습니다. 등록한 수신 장치를 선택하거나 다시 검색하세요."
        }
    }

    func connect(id: UUID) {
        guard sceneActive, let central, central.state == .poweredOn, let device = discovered[id], peripheral == nil else { return }
        setupTimeout?.cancel()
        central.stopScan()
        scanRequest.cancel()
        isScanning = false
        peripheral = device
        device.delegate = self
        status = "수신 장치에 안전하게 연결하고 있습니다…"
        let attempt = setupWindow.begin(now: ProcessInfo.processInfo.systemUptime)
        central.connect(device, options: nil)
        setupTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(BLESetupPolicy.connectionSeconds)) } catch { return }
            guard let self, self.peripheral === device,
                  self.setupWindow.expired(attempt: attempt, now: ProcessInfo.processInfo.systemUptime) else { return }
            self.disconnect(reason: "연결·페어링 대기 시간이 초과됐습니다. 보드의 등록 허용 상태를 확인하고 다시 연결하세요. 자동 재시도하지 않습니다.")
        }
    }

    func disconnect(reason: String) {
        setupTimeout?.cancel()
        setupTimeout = nil
        setupWindow.cancel()
        central?.stopScan()
        scanRequest.cancel()
        isScanning = false
        isReady = false
        let device = peripheral
        peripheral = nil
        rx = nil
        tx = nil
        decoder.reset()
        if let waiting = pending {
            pending = nil
            waiting.timeout?.cancel()
            waiting.continuation.resume(throwing: ClientError.invalid(reason))
        }
        device?.delegate = nil
        if let device { central?.cancelPeripheralConnection(device) }
        status = reason
        onStop?(reason)
    }

    // Exactly one command at a time. Every ATT fragment awaits didWriteValueFor,
    // and the next command waits for the matching protocol ACK. There are no retries.
    func exchange(_ request: BLEFrame, states: Set<ReceiverState>,
                  nextSequence: UInt16? = nil) async throws -> Acknowledgement {
        try Task.checkCancellation()
        guard pending == nil, let peripheral, peripheral.state == .connected, let rx, let tx,
              tx.isNotifying, central?.state == .poweredOn else {
            throw ClientError.invalid("블루투스를 사용할 수 없거나 이전 요청의 응답을 기다리고 있습니다.")
        }
        let limit = min(20, peripheral.maximumWriteValueLength(for: .withResponse))
        guard limit > 0 else { throw ClientError.invalid("이 장치는 코드 전송을 받을 수 없습니다.") }
        let encoded = request.encoded
        let fragments = stride(from: 0, to: encoded.count, by: limit).map {
            Data(encoded[$0..<min($0 + limit, encoded.count)])
        }
        let operationID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let waiting = Pending(id: operationID, request: request, states: states, nextSequence: nextSequence,
                                      fragments: fragments, continuation: continuation)
                pending = waiting
                waiting.timeout = Task { [weak self, id = waiting.id] in
                    do { try await Task.sleep(for: .seconds(BLESetupPolicy.acknowledgementSeconds)) } catch { return }
                    guard let self, self.pending?.id == id else { return }
                    self.disconnect(reason: "장치 응답 시간이 초과돼 중단했습니다. 이미 입력한 내용은 다시 보내지 않습니다.")
                }
                peripheral.writeValue(fragments[0], for: rx, type: .withResponse)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.pending?.id == operationID else { return }
                self.disconnect(reason: "작업을 취소했습니다. 수신 장치는 모든 키를 해제해야 합니다.")
            }
        }
    }

    private func finishIfReady() {
        guard let waiting = pending, waiting.written == waiting.fragments.count,
              let ack = waiting.ack else { return }
        pending = nil
        waiting.timeout?.cancel()
        waiting.continuation.resume(returning: ack)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            startScanIfReady()
        case .unknown, .resetting:
            if peripheral != nil { disconnect(reason: "블루투스 상태가 바뀌어 전송 승인을 취소했습니다.") }
            else { status = "블루투스를 준비하고 있습니다…" }
        case .poweredOff:
            disconnect(reason: "블루투스가 꺼져 연결을 중단했습니다. 수신 장치는 연결 상실 시 입력을 멈춰야 합니다.")
        case .unauthorized:
            disconnect(reason: "블루투스 권한이 없습니다. 아이폰 설정에서 이 앱의 블루투스 사용을 허용하세요.")
        case .unsupported:
            disconnect(reason: "이 기기는 필요한 블루투스 기능을 지원하지 않습니다.")
        @unknown default:
            disconnect(reason: "블루투스를 사용할 수 없습니다.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard isScanning else { return }
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard advertised.contains(Self.serviceID) else { return }
        discovered[device.identifier] = device
        guard !devices.contains(where: { $0.id == device.identifier }) else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "수신 장치"
        devices.append(DiscoveredReceiver(id: device.identifier, name: name))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { central.cancelPeripheralConnection(peripheral); return }
        status = "수신 장치의 코드 전송 기능을 확인하고 있습니다…"
        peripheral.discoverServices([Self.serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        disconnect(reason: "연결하지 못했습니다. 수신 보드의 등록 허용 상태와 페어링을 확인하세요.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        disconnect(reason: "수신 장치와 연결이 끊겨 승인을 취소했습니다. 이미 입력된 내용을 직접 확인하세요.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.serviceID }) else {
            disconnect(reason: "앱에서 사용하는 코드 수신 기능을 찾지 못했습니다. 기본 Nature80의 지원은 확인되지 않았습니다.")
            return
        }
        peripheral.discoverCharacteristics([Self.rxID, Self.txID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral, service.uuid == Self.serviceID else { return }
        guard error == nil,
              let rx = service.characteristics?.first(where: { $0.uuid == Self.rxID }),
              let tx = service.characteristics?.first(where: { $0.uuid == Self.txID }),
              rx.properties.contains(.write), tx.properties.contains(.notify) else {
            disconnect(reason: "장치에 필요한 코드 수신·응답 기능이 없습니다.")
            return
        }
        self.rx = rx
        self.tx = tx
        status = "장치 응답을 받을 준비를 하고 있습니다…"
        peripheral.setNotifyValue(true, for: tx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.txID else { return }
        guard error == nil, characteristic.isNotifying else {
            disconnect(reason: "수신 장치의 응답 알림을 사용할 수 없습니다.")
            return
        }
        guard let attempt = setupWindow.attempt else { return }
        Task { [weak self] in
            guard let self, peripheral === self.peripheral, self.setupWindow.attempt == attempt else { return }
            do {
                let hello = try BLEFrame(opcode: .hello)
                let ack = try await self.exchange(hello, states: [.connected], nextSequence: 0)
                guard peripheral === self.peripheral, self.setupWindow.attempt == attempt else { return }
                guard ack.typed == 0 else { throw ClientError.invalid("새 연결에서 이전 입력 기록이 보고돼 안전을 위해 중단했습니다.") }
                self.setupTimeout?.cancel()
                self.setupTimeout = nil
                self.setupWindow.cancel()
                self.isReady = true
                self.status = "수신 장치 연결 완료 · 입력 시작 전 보드의 확인 버튼을 눌러야 합니다"
            } catch {
                if peripheral === self.peripheral, self.setupWindow.attempt == attempt {
                    self.disconnect(reason: ClientError.userMessage(for: error))
                }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.rxID, let waiting = pending else { return }
        guard error == nil else { disconnect(reason: "장치 전송에 실패해 중단했습니다. 자동 재전송하지 않습니다."); return }
        waiting.written += 1
        if waiting.written < waiting.fragments.count {
            peripheral.writeValue(waiting.fragments[waiting.written], for: characteristic, type: .withResponse)
        } else { finishIfReady() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.txID else { return }
        guard error == nil, let bytes = characteristic.value else {
            disconnect(reason: "장치의 응답을 받지 못했습니다.")
            return
        }
        do {
            for frame in try decoder.append(bytes) {
                let ack = try Acknowledgement(frame: frame)
                if frame.opcode == .complete {
                    guard ack.requestOpcode == .start, ack.state == .complete, ack.errorCode == 0 else {
                        throw ClientError.invalid("장치의 완료 응답이 올바르지 않습니다.")
                    }
                    guard let onComplete else { throw ClientError.invalid("예상하지 못한 완료 응답을 받았습니다.") }
                    onComplete(ack)
                } else {
                    guard let waiting = pending, waiting.ack == nil else {
                        throw ClientError.invalid("예상하지 못했거나 중복된 장치 응답을 받았습니다.")
                    }
                    try ack.validate(for: waiting.request, states: waiting.states, nextSequence: waiting.nextSequence)
                    waiting.ack = ack
                    finishIfReady()
                }
            }
        } catch { disconnect(reason: ClientError.userMessage(for: error)) }
    }
}
