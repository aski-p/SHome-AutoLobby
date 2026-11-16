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
    @Published private(set) var status = "Disconnected — development-board service only"
    @Published private(set) var isReady = false
    @Published private(set) var isScanning = false
    var onStop: ((String) -> Void)?
    var onComplete: ((Acknowledgement) -> Void)?

    private var central: CBCentralManager?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var tx: CBCharacteristic?
    private var scanRequested = false
    private var decoder = FrameDecoder()
    private var setupTimeout: Task<Void, Never>?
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

    func scan() {
        guard peripheral == nil else { return }
        devices = []
        discovered = [:]
        scanRequested = true
        if let central {
            if central.state == .poweredOn { startScan() }
            else { centralManagerDidUpdateState(central) }
        } else {
            status = "Requesting Bluetooth availability…"
            central = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
    }

    private func startScan() {
        guard scanRequested, let central, central.state == .poweredOn else { return }
        isScanning = true
        status = "Scanning for experimental dev-board receivers…"
        // Never scan HID services, retrieve a known Nature80, or connect by product name.
        central.scanForPeripherals(withServices: [Self.serviceID],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        setupTimeout?.cancel()
        setupTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard let self, self.isScanning else { return }
            self.central?.stopScan()
            self.isScanning = false
            self.scanRequested = false
            self.status = "Scan ended. Select an enrolled dev board, or scan again."
        }
    }

    func connect(id: UUID) {
        guard let central, central.state == .poweredOn, let device = discovered[id], peripheral == nil else { return }
        setupTimeout?.cancel()
        central.stopScan()
        scanRequested = false
        isScanning = false
        peripheral = device
        device.delegate = self
        status = "Connecting — receiver must enforce encrypted, authenticated bonding"
        central.connect(device, options: nil)
        setupTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.disconnect(reason: "Connection/setup timed out. No transfer was resumed.")
        }
    }

    func disconnect(reason: String) {
        setupTimeout?.cancel()
        setupTimeout = nil
        central?.stopScan()
        scanRequested = false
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
            throw ClientError.invalid("BLE is unavailable or another command is awaiting acknowledgement.")
        }
        let limit = min(20, peripheral.maximumWriteValueLength(for: .withResponse))
        guard limit > 0 else { throw ClientError.invalid("Receiver cannot accept writes.") }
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
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    guard let self, self.pending?.id == id else { return }
                    self.disconnect(reason: "BLE acknowledgement timed out. Stopped; never replay partial typing.")
                }
                peripheral.writeValue(fragments[0], for: rx, type: .withResponse)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.pending?.id == operationID else { return }
                self.disconnect(reason: "Operation cancelled; receiver must release all keys.")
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
            if scanRequested { startScan() }
        case .unknown, .resetting:
            if peripheral != nil { disconnect(reason: "Bluetooth reset; transfer approval invalidated.") }
            else { status = "Bluetooth is initializing…" }
        case .poweredOff:
            disconnect(reason: "Bluetooth is off. Receiver disconnect/watchdog must stop typing.")
        case .unauthorized:
            disconnect(reason: "Bluetooth permission denied. Enable it in iOS Settings to use an approved dev board.")
        case .unsupported:
            disconnect(reason: "Bluetooth LE is unsupported on this device.")
        @unknown default:
            disconnect(reason: "Bluetooth is unavailable.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard isScanning else { return }
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard advertised.contains(Self.serviceID) else { return }
        discovered[device.identifier] = device
        guard !devices.contains(where: { $0.id == device.identifier }) else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "Experimental receiver"
        devices.append(DiscoveredReceiver(id: device.identifier, name: name))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { central.cancelPeripheralConnection(peripheral); return }
        status = "Discovering custom development service…"
        peripheral.discoverServices([Self.serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        disconnect(reason: "Could not connect. Confirm local enrollment and authenticated bonding on the dev board.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        disconnect(reason: "Receiver disconnected. Approval invalidated; compare any partial text manually.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.serviceID }) else {
            disconnect(reason: "Experimental service was not found. Stock Nature80 is not supported.")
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
            disconnect(reason: "Receiver lacks required write-with-response / notify characteristics.")
            return
        }
        self.rx = rx
        self.tx = tx
        status = "Enabling notifications before HELLO…"
        peripheral.setNotifyValue(true, for: tx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.txID else { return }
        guard error == nil, characteristic.isNotifying else {
            disconnect(reason: "Receiver notifications are unavailable.")
            return
        }
        Task { [weak self] in
            guard let self, peripheral === self.peripheral else { return }
            do {
                let hello = try BLEFrame(opcode: .hello)
                let ack = try await self.exchange(hello, states: [.connected], nextSequence: 0)
                guard peripheral === self.peripheral else { return }
                guard ack.typed == 0 else { throw ClientError.invalid("Fresh connection reported prior typing.") }
                self.setupTimeout?.cancel()
                self.setupTimeout = nil
                self.isReady = true
                self.status = "Custom dev board ready — physical start confirmation required"
            } catch {
                if peripheral === self.peripheral { self.disconnect(reason: error.localizedDescription) }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.rxID, let waiting = pending else { return }
        guard error == nil else { disconnect(reason: "BLE write failed. Stopped without retry."); return }
        waiting.written += 1
        if waiting.written < waiting.fragments.count {
            peripheral.writeValue(waiting.fragments[waiting.written], for: characteristic, type: .withResponse)
        } else { finishIfReady() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.txID else { return }
        guard error == nil, let bytes = characteristic.value else {
            disconnect(reason: "BLE notification failed.")
            return
        }
        do {
            for frame in try decoder.append(bytes) {
                let ack = try Acknowledgement(frame: frame)
                if frame.opcode == .complete {
                    guard ack.requestOpcode == .start, ack.state == .complete, ack.errorCode == 0 else {
                        throw ClientError.invalid("Invalid completion notification.")
                    }
                    guard let onComplete else { throw ClientError.invalid("Unexpected completion notification.") }
                    onComplete(ack)
                } else {
                    guard let waiting = pending, waiting.ack == nil else {
                        throw ClientError.invalid("Unsolicited or duplicate acknowledgement.")
                    }
                    try ack.validate(for: waiting.request, states: waiting.states, nextSequence: waiting.nextSequence)
                    waiting.ack = ack
                    finishIfReady()
                }
            }
        } catch { disconnect(reason: error.localizedDescription) }
    }
}
