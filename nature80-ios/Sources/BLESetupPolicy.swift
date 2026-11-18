import Foundation

enum ClientSceneState { case active, inactive, background }

// A tap can precede both the system permission reply and the return to the app.
// Consuming the request once prevents either callback from starting a second scan.
enum BLEScanRequest {
    case idle, pending, waitingForFirstAuthorization

    init() { self = .idle }
    var awaitingFirstAuthorization: Bool { self == .waitingForFirstAuthorization }

    mutating func begin(needsAuthorization: Bool) {
        self = needsAuthorization ? .waitingForFirstAuthorization : .pending
    }

    mutating func cancel() { self = .idle }

    mutating func takeIfReady(sceneActive: Bool, poweredOn: Bool, authorized: Bool) -> Bool {
        guard self != .idle, sceneActive, poweredOn, authorized else { return false }
        self = .idle
        return true
    }
}

enum BLESetupPolicy {
    static let scanSeconds: TimeInterval = 12
    static let connectionSeconds: TimeInterval = 45
    static let acknowledgementSeconds: TimeInterval = 5

    static func mayKeepConnection(scene: ClientSceneState, connecting: Bool, ready: Bool,
                                  pending: BLEFrame?, hasApproval: Bool, hasTransfer: Bool,
                                  busy: Bool, generating: Bool, awaitingFirstScanAuthorization: Bool = false) -> Bool {
        guard scene == .inactive, !ready, !hasApproval, !hasTransfer, !busy, !generating else { return false }
        if !connecting { return awaitingFirstScanAuthorization && pending == nil }
        guard let pending else { return true }
        return pending.opcode == .hello && pending.transferID == 0 && pending.sequence == 0 && pending.payload.isEmpty
    }
}

// Main-actor caller supplies monotonic uptime. One attempt cannot time out a
// later connection; successful HELLO and explicit disconnect invalidate it.
struct BLESetupWindow {
    private(set) var attempt: UUID?
    private var deadline: TimeInterval?

    mutating func begin(now: TimeInterval) -> UUID {
        let id = UUID()
        attempt = id
        deadline = now + BLESetupPolicy.connectionSeconds
        return id
    }

    mutating func cancel() { attempt = nil; deadline = nil }

    func expired(attempt id: UUID, now: TimeInterval) -> Bool {
        guard attempt == id, let deadline else { return false }
        return now >= deadline
    }
}
