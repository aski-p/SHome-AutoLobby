import Foundation

struct ChatGPTModel: Decodable, Identifiable, Equatable {
    let slug: String
    let displayName: String
    var id: String { slug }
    enum CodingKeys: String, CodingKey { case slug; case displayName = "display_name" }
}

enum ChatGPTClient {
    static func listModels(accessToken: String) async throws -> [ChatGPTModel] {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await OpenAIHTTP.data(for: request, limit: 1_048_576)
        guard response.statusCode == 200 else {
            throw failure(status: response.statusCode, data: data, requestID: response.value(forHTTPHeaderField: "x-request-id"))
        }
        return try parseModels(data)
    }

    static func parseModels(_ data: Data) throws -> [ChatGPTModel] {
        guard data.count <= 1_048_576,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["models"] as? [[String: Any]] else {
            throw ClientError.invalid("ChatGPT 계정의 모델 목록을 읽지 못했습니다.")
        }
        var seen = Set<String>()
        var models: [ChatGPTModel] = []
        for item in entries where item["visibility"] as? String == "list" {
            guard let slug = item["slug"] as? String, !slug.isEmpty, slug.count <= 200,
                  let name = item["display_name"] as? String, !name.isEmpty,
                  seen.insert(slug).inserted else { continue }
            models.append(ChatGPTModel(slug: slug, displayName: name))
            if models.count == 128 { break }
        }
        guard !models.isEmpty else { throw ClientError.invalid("이 계정에서 사용할 수 있는 ChatGPT 모델이 없습니다. 계정·워크스페이스·사용 권한을 확인하세요.") }
        return models
    }

    static func request(accessToken: String, model: String, prompt: String, language: String, kind: GenerationKind = .code) throws -> URLRequest {
        guard !accessToken.isEmpty, !accessToken.contains("\r"), !accessToken.contains("\n"),
              !model.isEmpty, model.count <= 200 else { throw ClientError.invalid("ChatGPT 로그인과 모델 선택을 먼저 완료하세요.") }
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, prompt.utf8.count <= 12000 else {
            throw ClientError.invalid("질문을 입력하세요. 질문은 12,000바이트 이내로 작성하세요.")
        }
        let instruction = kind == .taskPlan ? TaskPlanParser.instructions + "\nRequested programming language: " + language : "Return code only inside complete fenced code blocks. Do not call tools. Keep explanations outside code blocks. Requested language: " + language
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "instructions": instruction,
            "input": [["role": "user", "content": prompt]], "store": false, "stream": true
        ])
        return request
    }

    static func generate(accessToken: String, model: String, prompt: String, language: String,
                         transport: URLSession? = nil, kind: GenerationKind = .code) async throws -> GenerationResponse {
        let req = try request(accessToken: accessToken, model: model, prompt: prompt, language: language, kind: kind)
        let session = transport ?? OpenAIHTTP.session()
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw ClientError.invalid("ChatGPT 서버 응답을 확인할 수 없습니다.") }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes {
                guard body.count < 65536 else { break }
                body.append(byte)
            }
            throw failure(status: http.statusCode, data: body, requestID: http.value(forHTTPHeaderField: "x-request-id"))
        }
        do {
            // Decode the body, not just its Content-Type. Some successful
            // responses arrive as a completed Responses JSON object.
            var stream = ChatGPTStream()
            for try await byte in bytes {
                try Task.checkCancellation()
                try stream.consume(byte)
            }
            let code = try stream.finish()
            return GenerationResponse(blocks: try CodeFenceParser.extract(code), provider: .gpt, model: model, demo: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ClientError.invalid(ClientError.userMessage(for: error) + "\n" + responseContext(http))
        }
    }

    private static func responseContext(_ response: HTTPURLResponse) -> String {
        let rawType = response.value(forHTTPHeaderField: "Content-Type") ?? ""
        let mediaType = String(rawType.split(separator: ";", maxSplits: 1).first ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let safeType = mediaType.utf8.count <= 96 && mediaType.range(of: #"^[a-z0-9.+_-]+/[a-z0-9.+_-]+$"#, options: .regularExpression) != nil
        var details = ["HTTP \(response.statusCode)", "응답 형식: \(safeType ? mediaType : "확인 불가")"]
        if let id = safeDiagnostic(response.value(forHTTPHeaderField: "x-request-id")) { details.append("요청 ID: \(id)") }
        return details.joined(separator: " · ")
    }

    static func failure(status: Int, data: Data, requestID: String? = nil) -> ClientError {
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = root?["error"] as? [String: Any]
        let code = error?["code"] as? String
        var details = ["HTTP \(status)"]
        if let code = safeDiagnostic(code) { details.append("코드: \(code)") }
        if let parameter = safeDiagnostic(error?["param"] as? String) { details.append("항목: \(parameter)") }
        if let requestID = safeDiagnostic(requestID) { details.append("요청 ID: \(requestID)") }
        if error == nil, root?["detail"] != nil { details.append("응답 형식: detail") }
        // Never expose error.message/detail, headers, request bodies, URLs or tokens.
        return .invalid(failureReason(code: code, status: status).localizedDescription + "\n" + details.joined(separator: " · "))
    }

    static func failure(code: String?, status: Int = 0) -> ClientError {
        let reason = failureReason(code: code, status: status).localizedDescription
        guard let code = safeDiagnostic(code) else { return .invalid(reason) }
        return .invalid(reason + "\n스트림 오류 코드: " + code)
    }

    private static func safeDiagnostic(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 128,
              value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.\[\]-]*$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func failureReason(code: String?, status: Int) -> ClientError {
        switch code {
        case "subscription_sharing_usage_limit_exceeded":
            return .invalid("ChatGPT 구독 또는 이 앱의 사용 한도에 도달했습니다. ‘사용량 관리’에서 확인하세요. 자동 재시도하지 않습니다.")
        case "subscription_sharing_user_not_eligible", "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context":
            return .invalid("이 ChatGPT 계정·워크스페이스에서 앱의 구독 사용이 허용되지 않았습니다. 로그인 권한과 ChatGPT 설정을 확인하세요.")
        case "subscription_sharing_unsupported_capability", "subscription_sharing_route_not_supported":
            return .invalid("현재 ChatGPT 구독 연결에서 이 요청을 지원하지 않습니다. 다른 지원 모델을 선택하거나 앱 설정을 확인하세요.")
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
            return .invalid("ChatGPT 구독 사용 상태를 일시적으로 확인할 수 없습니다. 로그인 정보를 유지했습니다. 잠시 뒤 다시 시도하세요.")
        default:
            if status == 400 { return .invalid("ChatGPT가 요청 형식 또는 선택한 모델의 옵션을 지원하지 않았습니다. 아래 오류 코드와 항목을 확인하세요.") }
            if status == 401 { return .invalid("ChatGPT 인증을 확인하지 못했습니다. 계정 상태를 확인하고 다시 로그인하세요.") }
            if status == 403 { return .invalid("이 계정 또는 지역에서 요청이 허용되지 않았습니다. ChatGPT의 권한 설정을 확인하세요.") }
            if status == 429 { return .invalid("ChatGPT 요청 또는 사용 한도에 도달했습니다. ‘사용량 관리’에서 확인하세요.") }
            if status == 503 { return .invalid("ChatGPT 구독 추론 경로를 일시적으로 사용할 수 없습니다. 로그인은 유지됩니다. 잠시 뒤 직접 다시 시도하세요.") }
            return .invalid("ChatGPT 요청을 완료하지 못했습니다. 로그인 정보는 유지됩니다. 계정 상태와 연결을 확인하세요.")
        }
    }
}

struct ChatGPTStream {
    private enum Representation: Equatable { case undecided, events, json }
    private var representation = Representation.undecided
    private var jsonBody = Data()
    private var line = Data()
    private var dataLines: [String] = []
    private var eventBytes = 0
    private var totalBytes = 0
    private var text = ""
    private var completed = false
    private var terminal = false

    mutating func consume(_ byte: UInt8) throws {
        totalBytes += 1
        guard totalBytes <= 2_097_152, line.count < 262144 else {
            throw ClientError.invalid("ChatGPT 응답이 허용된 크기를 초과했습니다.")
        }
        if representation == .undecided {
            if [UInt8(9), 10, 13, 32].contains(byte) { return }
            if byte == 123 { representation = .json }
            else if [UInt8(58), 100, 101, 105, 114].contains(byte) { representation = .events }
            else { throw ClientError.invalid("ChatGPT 서버가 코드 응답 대신 다른 형식의 내용을 반환했습니다.") }
        }
        if representation == .json {
            guard jsonBody.count < 1_048_576 else { throw ClientError.invalid("ChatGPT JSON 응답이 허용된 크기를 초과했습니다.") }
            jsonBody.append(byte)
            return
        }
        if byte == 10 {
            guard let string = String(data: line, encoding: .utf8) else { throw ClientError.invalid("ChatGPT 응답의 문자 형식이 올바르지 않습니다.") }
            line.removeAll(keepingCapacity: true)
            let value = string.hasSuffix("\r") ? String(string.dropLast()) : string
            if value.isEmpty { try processEvent() }
            else if value.hasPrefix("data:") {
                let payload = value.dropFirst(5).hasPrefix(" ") ? String(value.dropFirst(6)) : String(value.dropFirst(5))
                eventBytes += payload.utf8.count
                guard eventBytes <= 1_048_576 else { throw ClientError.invalid("ChatGPT 응답 이벤트가 너무 큽니다.") }
                dataLines.append(payload)
            }
        } else { line.append(byte) }
    }

    private mutating func processEvent() throws {
        guard !dataLines.isEmpty else { return }
        let data = dataLines.joined(separator: "\n")
        dataLines.removeAll(keepingCapacity: true); eventBytes = 0
        if data == "[DONE]" { return }
        guard !terminal, let bytes = data.data(using: .utf8),
              let event = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let type = event["type"] as? String else { throw ClientError.invalid("ChatGPT 응답 순서나 형식이 올바르지 않습니다.") }
        switch type {
        case "response.output_text.delta":
            guard let delta = event["delta"] as? String else { throw ClientError.invalid("ChatGPT 코드 응답을 읽지 못했습니다.") }
            guard text.utf8.count + delta.utf8.count <= 262144 else { throw ClientError.invalid("생성된 코드가 너무 큽니다.") }
            text += delta
        case "response.completed":
            guard let response = event["response"] as? [String: Any], response["status"] as? String == "completed" else {
                throw ClientError.invalid("ChatGPT 코드 생성이 완료되지 않았습니다.")
            }
            if let full = try Self.outputText(response) { text = full }
            guard text.utf8.count <= 262144 else { throw ClientError.invalid("생성된 코드가 너무 큽니다.") }
            completed = true; terminal = true
        case "response.failed", "error":
            let response = event["response"] as? [String: Any]
            let error = response?["error"] as? [String: Any] ?? event["error"] as? [String: Any]
            throw ChatGPTClient.failure(code: error?["code"] as? String ?? event["code"] as? String)
        case "response.incomplete": throw ClientError.invalid("ChatGPT 응답이 중간에 끝났습니다. 코드를 승인하거나 전송하지 않았습니다.")
        case "response.refusal.delta", "response.refusal.done": throw ClientError.invalid("ChatGPT가 요청을 거절했습니다. 질문을 확인하세요.")
        default: break
        }
    }

    mutating func finish() throws -> String {
        if representation == .json {
            let response: [String: Any]
            do {
                guard let object = try JSONSerialization.jsonObject(with: jsonBody) as? [String: Any] else {
                    throw ClientError.invalid("ChatGPT JSON 응답의 형식이 올바르지 않습니다.")
                }
                response = object
            } catch { throw ClientError.invalid("ChatGPT JSON 응답을 끝까지 읽지 못했습니다.") }
            if response["error"] as? [String: Any] != nil || response["status"] as? String == "failed" {
                throw ChatGPTClient.failure(status: 200, data: jsonBody)
            }
            guard response["object"] as? String == "response", response["status"] as? String == "completed",
                  let full = try Self.outputText(response), !full.isEmpty else {
                throw ClientError.invalid("JSON 응답을 받았지만 ChatGPT의 정상 생성 완료와 코드 출력을 확인하지 못했습니다.")
            }
            return full
        }
        guard line.isEmpty, dataLines.isEmpty, completed else {
            throw ClientError.invalid("ChatGPT의 생성 완료를 확인하지 못했습니다. 중간 응답은 승인하거나 전송하지 않습니다.")
        }
        return text
    }

    private static func outputText(_ response: [String: Any]) throws -> String? {
        guard let output = response["output"] as? [[String: Any]] else { return nil }
        var full: [String] = []
        var bytes = 0
        for item in output where item["type"] as? String == "message" {
            if let status = item["status"] as? String, status != "completed" {
                throw ClientError.invalid("ChatGPT 메시지 생성이 완료되지 않았습니다.")
            }
            for part in item["content"] as? [[String: Any]] ?? [] {
                if part["type"] as? String == "refusal" { throw ClientError.invalid("ChatGPT가 요청을 거절했습니다. 질문을 확인하세요.") }
                if part["type"] as? String == "output_text", let value = part["text"] as? String {
                    bytes += value.utf8.count + (full.isEmpty ? 0 : 1)
                    guard bytes <= 262144 else { throw ClientError.invalid("생성된 코드가 너무 큽니다.") }
                    full.append(value)
                }
            }
        }
        return full.isEmpty ? nil : full.joined(separator: "\n")
    }
}

enum CodeFenceParser {
    static func extract(_ text: String) throws -> [CodeBlock] {
        guard text.utf8.count <= 262144 else { throw ClientError.invalid("코드 응답이 너무 큽니다.") }
        let opener = try NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})([A-Za-z0-9_+.#-]*)[ \t]*$"#)
        let lines = text.components(separatedBy: "\n")
        var marker: String?
        var language = "text"
        var content = ""
        var blocks: [CodeBlock] = []
        for (index, line) in lines.enumerated() {
            let fenceLine = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let current = marker {
                let trimmed = fenceLine.trimmingCharacters(in: .whitespaces)
                let leadingSpaces = fenceLine.prefix(while: { $0 == " " }).count
                if leadingSpaces <= 3, trimmed.count >= current.count,
                   trimmed.allSatisfy({ $0 == current.first! }) {
                    if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append(CodeBlock(language: language, code: content))
                    }
                    marker = nil; content = ""
                } else { content += line + (index < lines.count - 1 ? "\n" : "") }
            } else if let match = opener.firstMatch(in: fenceLine, range: NSRange(fenceLine.startIndex..., in: fenceLine)),
                      let m = Range(match.range(at: 1), in: fenceLine),
                      let l = Range(match.range(at: 2), in: fenceLine) {
                marker = String(fenceLine[m]); language = fenceLine[l].isEmpty ? "text" : String(fenceLine[l])
            }
        }
        guard marker == nil, !blocks.isEmpty, blocks.count <= 64 else {
            throw ClientError.invalid("닫힌 코드 블록을 확인하지 못했습니다. 코드 블록 형식으로 다시 요청하세요.")
        }
        return blocks
    }
}
