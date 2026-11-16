import Foundation
import CryptoKit

enum ClientError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let message): return message }
    }

    static func userMessage(for error: Error) -> String {
        if let known = error as? ClientError { return known.errorDescription ?? "작업을 완료하지 못했습니다." }
        if let auth = error as? OpenAIAuthError { return auth.errorDescription ?? "ChatGPT 계정 연결을 확인하지 못했습니다." }
        if let network = error as? URLError {
            switch network.code {
            case .notConnectedToInternet: return "인터넷에 연결되지 않았습니다. 아이폰의 Wi-Fi 또는 데이터 연결을 확인하세요."
            case .timedOut: return "서버 응답 시간이 초과됐습니다. 서버 상태를 확인하고 다시 시도하세요."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "서버에 연결하지 못했습니다. 실제 서버 주소와 서버 실행 상태를 확인하세요."
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
                return "서버의 안전한 HTTPS 연결을 확인하지 못했습니다. 신뢰할 수 있는 인증서와 서버 주소를 확인하세요."
            case .cancelled: return "요청을 취소했습니다."
            default: return "네트워크 요청에 실패했습니다. 연결 상태와 서버 설정을 확인하세요."
            }
        }
        return "작업을 완료하지 못했습니다. 설정과 연결 상태를 확인한 뒤 다시 시도해 주세요."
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
        guard payload.count <= 128 else { throw ClientError.invalid("한 번에 보낼 수 있는 데이터 크기를 초과했습니다.") }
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
                    throw ClientError.invalid("장치 응답의 형식이 올바르지 않습니다.")
                }
                let length = Int(buffer.readUInt16(10))
                guard length <= 128 else { throw ClientError.invalid("장치 응답이 허용된 크기를 초과했습니다.") }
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
            throw ClientError.invalid("장치의 확인 응답이 올바르지 않습니다.")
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
            throw ClientError.invalid("장치 응답이 현재 요청과 일치하지 않아 중복 입력을 막기 위해 연결을 끊었습니다.")
        }
        guard errorCode == 0 else {
            throw ClientError.invalid("장치가 요청을 거부했습니다(오류 \(errorCode)). 연결 상태와 보드의 물리 확인 버튼을 확인하세요. 자동 재시도하지 않습니다.")
        }
        guard states.contains(state), nextSequence == nil || self.nextSequence == nextSequence else {
            throw ClientError.invalid("장치 상태나 코드 전송 순서가 일치하지 않습니다.")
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
            throw ClientError.invalid("1~16,384바이트의 코드를 선택한 뒤 승인하세요.")
        }
        guard bytes.allSatisfy({ (0x20...0x7e).contains($0) || $0 == 0x0a || $0 == 0x09 }) else {
            throw ClientError.invalid("현재 키보드 전송은 영문 ASCII·줄바꿈·탭만 지원합니다. 한글·Unicode·CR 등은 보낼 수 없습니다. 코드를 직접 수정하세요. 자동 변환하지 않습니다.")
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
