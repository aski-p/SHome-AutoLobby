import Foundation

enum ClientSceneState { case active, inactive, background }

enum BLESetupPolicy {
    static let scanSeconds: TimeInterval = 12
    static let connectionSeconds: TimeInterval = 45
    static let acknowledgementSeconds: TimeInterval = 5

    static func mayKeepConnection(scene: ClientSceneState, connecting: Bool, ready: Bool,
                                  pending: BLEFrame?, hasApproval: Bool, hasTransfer: Bool,
                                  busy: Bool, generating: Bool) -> Bool {
        guard scene == .inactive, connecting, !ready, !hasApproval, !hasTransfer, !busy, !generating else { return false }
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
