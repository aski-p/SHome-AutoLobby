import Foundation
import CryptoKit

enum ClientError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let message): return message }
    }
}

enum WireOpcode: UInt8 {
    case hello = 1, prepare = 2, chunk = 3, arm = 4, start = 5
    case pause = 6, resume = 7, abort = 8, ack = 128, complete = 129
}

enum ReceiverState: UInt8 {
    case disconnected = 0, connected = 1, prepared = 2, armed = 3
    case typing = 4, paused = 5, complete = 6, aborted = 7
}

struct BLEFrame {
    let opcode: WireOpcode
    let transferID: UInt32
    let sequence: UInt16
    let payload: Data

    init(opcode: WireOpcode, transferID: UInt32 = 0, sequence: UInt16 = 0,
         payload: Data = Data()) throws {
        guard payload.count <= 128 else { throw ClientError.invalid("Frame payload exceeds 128 bytes.") }
        self.opcode = opcode
        self.transferID = transferID
        self.sequence = sequence
        self.payload = payload
    }

    var encoded: Data {
        var bytes = Data([0x4e, 1, opcode.rawValue, 0])
        bytes.appendLE(transferID)
        bytes.appendLE(sequence)
        bytes.appendLE(UInt16(payload.count))
        bytes.append(payload)
        return bytes
    }
}

// One bounded in-progress frame. Supports arbitrary GATT fragmentation and coalescing.
struct FrameDecoder {
    private var buffer = Data()
    mutating func reset() { buffer.removeAll(keepingCapacity: false) }

    mutating func append(_ incoming: Data) throws -> [BLEFrame] {
        var result: [BLEFrame] = []
        do {
            for byte in incoming {
                buffer.append(byte)
                guard buffer.count >= 12 else { continue }
                guard buffer[0] == 0x4e, buffer[1] == 1, buffer[3] == 0,
                      let opcode = WireOpcode(rawValue: buffer[2]) else {
                    throw ClientError.invalid("Malformed BLE header.")
                }
                let length = Int(buffer.readUInt16(10))
                guard length <= 128 else { throw ClientError.invalid("Oversized BLE frame.") }
                if buffer.count == 12 + length {
                    result.append(try BLEFrame(opcode: opcode, transferID: buffer.readUInt32(4),
                                              sequence: buffer.readUInt16(8), payload: Data(buffer.dropFirst(12))))
                    buffer = Data()
                }
            }
            return result
        } catch {
            reset()
            throw error
        }
    }
}

struct Acknowledgement {
    let frame: BLEFrame
    let requestOpcode: WireOpcode
    let state: ReceiverState
    let nextSequence: UInt16
    let typed: UInt32
    let errorCode: UInt8

    init(frame: BLEFrame) throws {
        guard [.ack, .complete].contains(frame.opcode), frame.payload.count == 9,
              let request = WireOpcode(rawValue: frame.payload[0]), request.rawValue <= 8,
              let state = ReceiverState(rawValue: frame.payload[1]), frame.payload[8] <= 10 else {
            throw ClientError.invalid("Malformed acknowledgement.")
        }
        self.frame = frame
        requestOpcode = request
        self.state = state
        nextSequence = frame.payload.readUInt16(2)
        typed = frame.payload.readUInt32(4)
        errorCode = frame.payload[8]
    }

    func validate(for request: BLEFrame, states: Set<ReceiverState>, nextSequence: UInt16?) throws {
        guard frame.opcode == .ack, frame.transferID == request.transferID,
              frame.sequence == request.sequence, requestOpcode == request.opcode else {
            throw ClientError.invalid("Stale or mismatched acknowledgement; disconnected to prevent replay.")
        }
        guard errorCode == 0 else {
            throw ClientError.invalid("Receiver rejected \(requestOpcode): error \(errorCode). Start/resume are never retried; check the physical confirmation button.")
        }
        guard states.contains(state), nextSequence == nil || self.nextSequence == nextSequence else {
            throw ClientError.invalid("Receiver state or next chunk sequence is inconsistent.")
        }
    }
}

struct ApprovedCode {
    let bytes: Data
    let digest: Data

    init(code: String) throws {
        bytes = try Self.validate(code)
        digest = Data(SHA256.hash(data: bytes))
    }

    static func validate(_ code: String) throws -> Data {
        let bytes = Data(code.utf8)
        guard (1...16384).contains(bytes.count) else {
            throw ClientError.invalid("Choose 1–16,384 bytes of code before approval.")
        }
        guard bytes.allSatisfy({ (0x20...0x7e).contains($0) || $0 == 0x0a || $0 == 0x09 }) else {
            throw ClientError.invalid("Typing supports English US printable ASCII plus LF and TAB only. Unicode, Hangul, CR and other control characters cannot be transferred. Edit the preview explicitly; no text is silently converted.")
        }
        return bytes
    }

    func matches(_ code: String) -> Bool {
        let current = Data(code.utf8)
        return current == bytes && Data(SHA256.hash(data: current)) == digest
    }

    var shortHash: String { digest.map { String(format: "%02x", $0) }.joined() }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
    func readUInt16(_ offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | (UInt16(self[startIndex + offset + 1]) << 8)
    }
    func readUInt32(_ offset: Int) -> UInt32 {
        UInt32(self[startIndex + offset]) | (UInt32(self[startIndex + offset + 1]) << 8)
        | (UInt32(self[startIndex + offset + 2]) << 16) | (UInt32(self[startIndex + offset + 3]) << 24)
    }
}
