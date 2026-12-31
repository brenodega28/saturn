import Foundation

public struct TokenUsage: Sendable, Hashable {
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var cacheWrite: Int

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    public var total: Int { input + output + cacheRead + cacheWrite }
}

public struct ToolCall: Sendable, Hashable {
    public let id: String
    public let name: String
    public let input: JSONValue
    public var parentToolUseID: String?
}

public struct ToolResult: Sendable, Hashable {
    public let toolUseID: String
    public let content: String
    public let isError: Bool
}

public struct TurnResult: Sendable, Hashable {
    public let subtype: String
    public let isError: Bool
    public let text: String?
    public let totalCostUSD: Double
    public let usage: TokenUsage
    public let permissionDenials: [String]
    public let durationMS: Int
    public var terminalReason: String? = nil
    public var apiErrorStatus: Int? = nil
    public var processOutputTokens: Int? = nil

    public var wasInterrupted: Bool { subtype == "error_during_execution" }
    public var isAPIError: Bool {
        guard isError else { return false }
        if terminalReason == "api_error" { return true }
        return text.map(ProviderFailover.isLimitMessage) ?? false
    }
}

public struct SessionInfo: Sendable, Hashable {
    public let sessionID: String
    public let model: String
    public let cwd: String
    public let version: String?
    public let apiKeySource: String?
    public let permissionMode: String?

    public init(sessionID: String, model: String, cwd: String, version: String?, apiKeySource: String? = nil, permissionMode: String? = nil) {
        self.sessionID = sessionID
        self.model = model
        self.cwd = cwd
        self.version = version
        self.apiKeySource = apiKeySource
        self.permissionMode = permissionMode
    }
}

public enum SaturnNotice: String, Sendable, Hashable, Codable {
    case started
    case paused
    case resumed
    case stopped
    case restarted
    case interrupted
    case takenOver
    case handedBack
    case retrying
    case providerSwitched
    case restoringWorktree
    case permissionModeLowered
    case failed
    case cleared
}

extension SaturnNotice {
    init(stopping status: AgentStatus) {
        switch status {
        case .paused: self = .paused
        case .takenOver: self = .takenOver
        case .interrupted: self = .interrupted
        default: self = .stopped
        }
    }
}

public enum ClaudeEvent: Sendable, Hashable {
    case sessionStarted(SessionInfo)
    case userMessage(String)
    case assistantText(String)
    case toolCall(ToolCall)
    case toolResult(ToolResult)
    case turnCompleted(TurnResult)
    case notice(SaturnNotice, detail: String?)
    case thinking(String)
    case thinkingTokens(Int)
    case messageStarted
    case thinkingStarted(index: Int)
    case assistantTextDelta(index: Int, text: String)
    case thinkingDelta(index: Int, text: String)
    case blockStopped(index: Int)
    case messageStopped
    case apiRetry(APIRetry)
    case apiError(ClaudeAPIError)
    case contextUsage(Int)
    case backgroundJobStarted(LiveBackgroundJob)
    case backgroundJobEnded(id: String)

    public var isPartial: Bool {
        switch self {
        case .messageStarted, .thinkingStarted, .assistantTextDelta, .thinkingDelta, .blockStopped, .messageStopped, .apiRetry, .contextUsage,
             .backgroundJobStarted, .backgroundJobEnded: true
        default: false
        }
    }

    public var isWorkerOutput: Bool {
        switch self {
        case .assistantText, .toolCall, .toolResult, .thinking, .messageStarted, .thinkingStarted, .assistantTextDelta, .thinkingDelta: true
        default: false
        }
    }

    public static func parse(line: String) -> [ClaudeEvent] {
        guard let json = JSONValue.parse(line) else { return [] }
        if json["type"] == nil, let event = json["event"]?.string {
            return parseAntigravity(event: event, json: json)
        }
        guard let type = json["type"]?.string else { return [] }
        switch type {
        case "stream_event":
            return streamEvent(json["event"]).map { [$0] } ?? []
        case "system":
            if json["subtype"]?.string == "thinking_tokens" {
                return json["estimated_tokens"]?.int.map { [.thinkingTokens($0)] } ?? []
            }
            if let jobEvent = backgroundJobEvent(json) {
                return [jobEvent]
            }
            if json["subtype"]?.string == "api_retry" {
                return [.apiRetry(APIRetry(
                    attempt: json["attempt"]?.int ?? 0,
                    maxRetries: json["max_retries"]?.int ?? 0,
                    delayMS: json["retry_delay_ms"]?.int ?? 0,
                    status: json["error_status"]?.int,
                    error: json["error"]?.string
                ))]
            }
            guard json["subtype"]?.string == "init", let sessionID = json["session_id"]?.string else { return [] }
            return [.sessionStarted(SessionInfo(
                sessionID: sessionID,
                model: json["model"]?.string ?? "",
                cwd: json["cwd"]?.string ?? "",
                version: json["claude_code_version"]?.string,
                apiKeySource: json["apiKeySource"]?.string,
                permissionMode: json["permissionMode"]?.string
            ))]
        case "assistant":
            if json["is_api_error_message"]?.bool == true {
                let text = contentBlocks(json).compactMap { $0["text"]?.string }.joined(separator: "\n")
                return [.apiError(ClaudeAPIError(kind: json["error"]?.string ?? "unknown", message: text))]
            }
            var events = contentBlocks(json).flatMap { block -> [ClaudeEvent] in
                switch block["type"]?.string {
                case "text":
                    return block["text"]?.string.flatMap { $0.isEmpty ? nil : [.assistantText($0)] } ?? []
                case "thinking":
                    return [.thinking(block["thinking"]?.string ?? "")]
                case "tool_use":
                    guard let id = block["id"]?.string, let name = block["name"]?.string else { return [] }
                    let call = ToolCall(id: id, name: name, input: block["input"] ?? .null, parentToolUseID: json["parent_tool_use_id"]?.string)
                    return [.toolCall(call)] + (BackgroundJobCall.stoppedJobID(by: call).map { [.backgroundJobEnded(id: $0)] } ?? [])
                default:
                    return []
                }
            }
            if let usage = json["message"]?["usage"] {
                let tokens = (usage["input_tokens"]?.int ?? 0)
                    + (usage["cache_read_input_tokens"]?.int ?? 0)
                    + (usage["cache_creation_input_tokens"]?.int ?? 0)
                if tokens > 0 { events.append(.contextUsage(tokens)) }
            }
            return events
        case "user":
            if let text = json["message"]?["content"]?.string {
                return [.userMessage(text)]
            }
            let blocks = contentBlocks(json)
            if blocks.contains(where: { $0["type"]?.string == "image" }) {
                let parts = blocks.compactMap { block -> String? in
                    switch block["type"]?.string {
                    case "text": block["text"]?.string
                    case "image": ChatAttachment.imagePlaceholder
                    default: nil
                    }
                }
                return [.userMessage(parts.joined(separator: "\n"))]
            }
            return blocks.compactMap { block in
                switch block["type"]?.string {
                case "text":
                    return block["text"]?.string.map(ClaudeEvent.userMessage)
                case "tool_result":
                    guard let id = block["tool_use_id"]?.string else { return nil }
                    return .toolResult(ToolResult(
                        toolUseID: id,
                        content: text(of: block["content"]),
                        isError: block["is_error"]?.bool ?? false
                    ))
                default:
                    return nil
                }
            }
        case "result":
            let usage = json["usage"]
            return [.turnCompleted(TurnResult(
                subtype: json["subtype"]?.string ?? "",
                isError: json["is_error"]?.bool ?? false,
                text: json["result"]?.string,
                totalCostUSD: json["total_cost_usd"]?.double ?? 0,
                usage: TokenUsage(
                    input: usage?["input_tokens"]?.int ?? 0,
                    output: usage?["output_tokens"]?.int ?? 0,
                    cacheRead: usage?["cache_read_input_tokens"]?.int ?? 0,
                    cacheWrite: usage?["cache_creation_input_tokens"]?.int ?? 0
                ),
                permissionDenials: (json["permission_denials"]?.array ?? []).compactMap { $0["tool_name"]?.string },
                durationMS: json["duration_ms"]?.int ?? 0,
                terminalReason: json["terminal_reason"]?.string,
                apiErrorStatus: json["api_error_status"]?.int,
                processOutputTokens: json["modelUsage"]?.object.map { models in
                    models.values.reduce(0) { $0 + ($1["outputTokens"]?.int ?? 0) }
                }
            ))]
        case "saturn":
            guard let notice = json["event"]?.string.flatMap(SaturnNotice.init(rawValue:)) else { return [] }
            return [.notice(notice, detail: json["detail"]?.string)]
        default:
            return []
        }
    }

    public static func userLine(_ text: String) -> String {
        JSONValue.object([
            "type": .string("user"),
            "message": .object(["role": .string("user"), "content": .string(text)]),
        ]).compactJSON
    }

    public static let omittedImageData = "omitted"

    public static func userLine(_ text: String, images: [ChatAttachment], includingImageData: Bool = true) -> String {
        let imageBlocks = images.compactMap { attachment -> JSONValue? in
            guard case .image(_, let mediaType, _, let data) = attachment else { return nil }
            return .object([
                "type": .string("image"),
                "source": .object([
                    "type": .string("base64"),
                    "media_type": .string(mediaType),
                    "data": .string(includingImageData ? data.base64EncodedString() : omittedImageData),
                ]),
            ])
        }
        guard !imageBlocks.isEmpty else { return userLine(text) }
        let textBlocks: [JSONValue] = text.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(text)])]
        return JSONValue.object([
            "type": .string("user"),
            "message": .object(["role": .string("user"), "content": .array(textBlocks + imageBlocks)]),
        ]).compactJSON
    }

    public static func interruptLine(requestID: String) -> String {
        JSONValue.object([
            "type": .string("control_request"),
            "request_id": .string(requestID),
            "request": .object(["subtype": .string("interrupt")]),
        ]).compactJSON
    }

    public static func noticeLine(_ notice: SaturnNotice, detail: String? = nil, at date: Date = .now) -> String {
        var object: [String: JSONValue] = [
            "type": .string("saturn"),
            "event": .string(notice.rawValue),
            "at": .number(date.timeIntervalSince1970),
        ]
        if let detail { object["detail"] = .string(detail) }
        return JSONValue.object(object).compactJSON
    }

    private static func streamEvent(_ event: JSONValue?) -> ClaudeEvent? {
        guard let event, let type = event["type"]?.string else { return nil }
        switch type {
        case "message_start":
            return .messageStarted
        case "message_stop":
            return .messageStopped
        case "content_block_start":
            guard let index = event["index"]?.int, event["content_block"]?["type"]?.string == "thinking" else { return nil }
            return .thinkingStarted(index: index)
        case "content_block_delta":
            guard let index = event["index"]?.int, let delta = event["delta"] else { return nil }
            switch delta["type"]?.string {
            case "text_delta":
                return delta["text"]?.string.map { .assistantTextDelta(index: index, text: $0) }
            case "thinking_delta":
                return delta["thinking"]?.string.map { .thinkingDelta(index: index, text: $0) }
            default:
                return nil
            }
        case "content_block_stop":
            return event["index"]?.int.map { .blockStopped(index: $0) }
        default:
            return nil
        }
    }

    private static func parseAntigravity(event: String, json: JSONValue) -> [ClaudeEvent] {
        switch event {
        case "init":
            guard let sessionID = json["conversation_id"]?.string, !sessionID.isEmpty else { return [] }
            let info = json["init"]
            return [.sessionStarted(SessionInfo(
                sessionID: sessionID,
                model: info?["model"]?.string ?? "",
                cwd: info?["cwd"]?.string ?? "",
                version: nil,
                apiKeySource: nil,
                permissionMode: info?["permission_mode"]?.string
            ))]
        case "step_update":
            guard let update = json["step_update"], let stepType = update["step_type"]?.string else { return [] }
            let index = update["step_index"]?.int ?? 0
            let state = update["state"]?.string ?? ""
            switch stepType {
            case "agent_response":
                var events: [ClaudeEvent] = []
                if let delta = update["text_delta"]?.string, !delta.isEmpty {
                    events.append(.assistantTextDelta(index: index, text: delta))
                }
                if state == "DONE" {
                    events.append(.blockStopped(index: index))
                }
                return events
            case "tool":
                let info = update["tool_info"]
                let name = info?["name"]?.string ?? update["tool_name"]?.string ?? "tool"
                let input = info?["parameters"] ?? .object([:])
                let toolID = "agy-step-\(index)"
                if state == "DONE" {
                    let errorMessage = info?["error"]?["message"]?.string
                    let output = errorMessage ?? info?["output"]?.string ?? ""
                    return [
                        .messageStopped,
                        .toolCall(ToolCall(id: toolID, name: name, input: input, parentToolUseID: nil)),
                        .toolResult(ToolResult(toolUseID: toolID, content: output, isError: errorMessage != nil)),
                    ]
                }
                return [
                    .messageStopped,
                    .toolCall(ToolCall(id: toolID, name: name, input: input, parentToolUseID: nil)),
                ]
            default:
                return []
            }
        case "result":
            guard let result = json["result"] else { return [] }
            let status = result["status"]?.string ?? ""
            let isError = status != "SUCCESS"
            let response = result["response"]?.string
            let errorText = result["error"]?.string
            let usage = result["usage"]
            let durationMS = Int(((result["duration_seconds"]?.double) ?? 0) * 1000)
            let tokenUsage = TokenUsage(
                input: usage?["input_tokens"]?.int ?? 0,
                output: usage?["output_tokens"]?.int ?? 0,
                cacheRead: usage?["cache_read_tokens"]?.int ?? 0,
                cacheWrite: 0
            )
            let turnResult = TurnResult(
                subtype: isError ? status.lowercased() : "success",
                isError: isError,
                text: isError ? (errorText ?? response) : response,
                totalCostUSD: 0,
                usage: tokenUsage,
                permissionDenials: [],
                durationMS: durationMS,
                terminalReason: isError ? "api_error" : nil
            )
            var events: [ClaudeEvent] = []
            if isError {
                let message = errorText ?? response ?? "Antigravity returned status \(status)."
                let lower = message.lowercased()
                let kind: String
                if lower.contains("authentication") || lower.contains("login") || lower.contains("unauthorized") {
                    kind = "authentication_failed"
                } else if ProviderFailover.isLimitMessage(message) {
                    kind = "rate_limit"
                } else if lower.contains("invalid model") || lower.contains("not recognized") {
                    kind = "invalid_request"
                } else {
                    kind = "invalid_request"
                }
                events.append(.apiError(ClaudeAPIError(kind: kind, message: message)))
            } else if let response, !response.isEmpty {
                events.append(.assistantText(response))
            }
            events.append(.turnCompleted(turnResult))
            return events
        default:
            return []
        }
    }

    private static func contentBlocks(_ json: JSONValue) -> [JSONValue] {
        json["message"]?["content"]?.array ?? []
    }

    private static func text(of content: JSONValue?) -> String {
        switch content {
        case .string(let text): text
        case .array(let blocks): blocks.compactMap { $0["text"]?.string }.joined(separator: "\n")
        default: ""
        }
    }
}
