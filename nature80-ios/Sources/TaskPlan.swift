import Foundation
import CoreFoundation

enum GenerationKind: String, CaseIterable, Identifiable {
    case taskPlan = "작업 계획", code = "코드 생성"
    var id: String { rawValue }
}

struct TaskPlan {
    struct Step: Identifiable {
        let id: String
        let title: String
        let preconditions: [String]
        let text: String
    }
    let summary: String
    let steps: [Step]
    // Memory only: never log, persist, or transmit this document as keyboard input.
    let originalJSON: String
}

enum TaskPlanParser {
    static let instructions = """
    Propose a keyboard typing plan for the user's task. Return exactly one complete fenced json block.
    Schema: {"version":1,"summary":"Korean summary","steps":[{"id":"unique-id","title":"Korean title","preconditions":["Korean condition the user must check on the PC"],"action":"type_text","text":"exact text to type"}]}.
    Use only these keys and type_text actions, 1 to 16 steps. Each text must be nonempty ASCII with only printable characters, LF and Tab, at most 16384 UTF-8 bytes; total text at most 65536 bytes. JSON at most 65536 bytes.
    You cannot see the PC, switch applications, press shortcuts or verify success. The user opens the target editor and confirms each step. LF and Tab become real Enter and Tab keys: describe required focus and editor conditions. Do not call tools or invent completed actions. Do not include executable actions outside text. Do not add an Enter just to execute a command. If the task cannot be expressed with these capabilities, explain why outside a plan instead of fabricating a supported plan.
    """
    private static func invalid() -> ClientError {
        .invalid("작업 계획을 확인하지 못했습니다. 버전 1의 type_text 단계만 지원하며 모든 단계가 유효해야 합니다. 단축키·앱 전환·한글 입력은 지원하지 않습니다. 다시 요청하세요.")
    }
    static func parse(_ blocks: [CodeBlock]) throws -> TaskPlan {
        guard blocks.count == 1, blocks[0].language == "json" else { throw invalid() }
        let original = blocks[0].code
        let data = Data(original.utf8)
        guard data.count <= 65536,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw invalid() }
        try rejectDuplicateKeys(data)
        guard Set(root.keys) == ["version", "summary", "steps"],
              let version = root["version"] as? NSNumber,
              CFGetTypeID(version) != CFBooleanGetTypeID(), version.stringValue == "1",
              let summary = root["summary"] as? String, bounded(summary, 2048),
              let entries = root["steps"] as? [[String: Any]], (1...16).contains(entries.count) else { throw invalid() }
        var ids = Set<String>(), steps: [TaskPlan.Step] = []
        var total = 0
        for entry in entries {
            guard Set(entry.keys) == ["id", "title", "preconditions", "action", "text"],
                  entry["action"] as? String == "type_text",
                  let id = entry["id"] as? String, bounded(id, 64), ids.insert(id).inserted,
                  let title = entry["title"] as? String, bounded(title, 512),
                  let conditions = entry["preconditions"] as? [String], (1...8).contains(conditions.count),
                  conditions.allSatisfy({ bounded($0, 1024) }),
                  let text = entry["text"] as? String else { throw invalid() }
            let bytes = try ApprovedCode.validate(text)
            total += bytes.count
            guard total <= 65536 else { throw invalid() }
            steps.append(.init(id: id, title: title, preconditions: conditions, text: text))
        }
        return TaskPlan(summary: summary, steps: steps, originalJSON: original)
    }
    private static func bounded(_ value: String, _ limit: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= limit
    }
    // JSONSerialization validates grammar first. This pass rejects duplicate object keys,
    // including escaped spellings, before decoded dictionaries can hide the ambiguity.
    private static func rejectDuplicateKeys(_ data: Data) throws {
        let bytes = Array(data)
        var objects: [Set<String>?] = []
        var i = 0
        while i < bytes.count {
            switch bytes[i] {
            case 123: objects.append([]); i += 1
            case 91: objects.append(nil); i += 1
            case 125, 93: _ = objects.popLast(); i += 1
            case 34:
                let start = i
                i += 1
                while i < bytes.count {
                    if bytes[i] == 92 { i += 2; continue }
                    if bytes[i] == 34 { break }
                    i += 1
                }
                guard i < bytes.count else { throw invalid() }
                i += 1
                var next = i
                while next < bytes.count && [UInt8(32), 9, 10, 13].contains(bytes[next]) { next += 1 }
                if next < bytes.count && bytes[next] == 58 {
                    let key = try JSONDecoder().decode(String.self, from: Data(bytes[start..<i]))
                    guard !objects.isEmpty, var keys = objects[objects.count - 1], keys.insert(key).inserted else { throw invalid() }
                    objects[objects.count - 1] = keys
                }
            default: i += 1
            }
        }
    }
}
