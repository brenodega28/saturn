import Foundation

public enum ActivityKind: String, Codable, Sendable, Hashable, CaseIterable {
    case edited
    case ranTests
    case ranE2ETests
    case builtApp
    case tookScreenshots
    case checkedScreenshots
    case ranCommands
    case read
    case searched
    case fetchedWeb
    case other
}

public enum ActivityAction: Sendable, Hashable {
    case edited(files: [String])
    case ranTests
    case ranE2ETests
    case builtApp
    case tookScreenshots(count: Int)
    case checkedScreenshots(count: Int)
    case read(files: [String])
    case searched(count: Int)
    case fetchedWeb(count: Int)
    case ranCommands(count: Int)
    case other(name: String, count: Int)

    public var kind: ActivityKind {
        switch self {
        case .edited: .edited
        case .ranTests: .ranTests
        case .ranE2ETests: .ranE2ETests
        case .builtApp: .builtApp
        case .tookScreenshots: .tookScreenshots
        case .checkedScreenshots: .checkedScreenshots
        case .read: .read
        case .searched: .searched
        case .fetchedWeb: .fetchedWeb
        case .ranCommands: .ranCommands
        case .other: .other
        }
    }

    public var key: String {
        if case .other(let name, _) = self { return "other:\(name)" }
        return kind.rawValue
    }

    public var count: Int {
        switch self {
        case .edited(let files), .read(let files): files.count
        case .ranTests, .ranE2ETests, .builtApp: 1
        case .tookScreenshots(let count), .checkedScreenshots(let count), .searched(let count),
             .fetchedWeb(let count), .ranCommands(let count), .other(_, let count): count
        }
    }

    public var label: String {
        switch self {
        case .edited(let files): "Edited \(Self.counted(files.count, "file"))"
        case .ranTests: "Ran tests"
        case .ranE2ETests: "Ran e2e tests"
        case .builtApp: "Built the app"
        case .tookScreenshots(let count): count > 0 ? "Took \(Self.counted(count, "screenshot"))" : "Took screenshots"
        case .checkedScreenshots(let count): "Checked \(Self.counted(count, "screenshot"))"
        case .read(let files): "Read \(Self.counted(files.count, "file"))"
        case .searched(let count): "Searched \(Self.times(count))"
        case .fetchedWeb(let count): "Browsed the web \(Self.times(count))"
        case .ranCommands(let count): "Ran \(Self.counted(count, "command"))"
        case .other(let name, let count): count > 1 ? "Used \(name) \(Self.times(count))" : "Used \(name)"
        }
    }

    static func counted(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    static func times(_ count: Int) -> String {
        count == 1 ? "once" : "\(count) times"
    }
}

public enum ActivityClassifier {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic"]

    public static func action(for tool: ToolActivity) -> ActivityAction {
        actions(for: tool).first ?? .ranCommands(count: 1)
    }

    public static func actions(for tool: ToolActivity) -> [ActivityAction] {
        switch ToolKind(name: tool.name) {
        case .edit:
            return [.edited(files: tool.filePath.map { [$0] } ?? [])]
        case .read where isImage(tool.filePath):
            return [.checkedScreenshots(count: 1)]
        case .read:
            return [.read(files: tool.filePath.map { [$0] } ?? [])]
        case .shell:
            return shellActions(tool.input["command"]?.string ?? "")
        case .search:
            return [.searched(count: 1)]
        case .webFetch, .webSearch:
            return [.fetchedWeb(count: 1)]
        default:
            return [.other(name: displayName(ofTool: tool.name), count: 1)]
        }
    }

    public static func isImage(_ path: String?) -> Bool {
        guard let path else { return false }
        return imageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    static func shellActions(_ command: String) -> [ActivityAction] {
        var found: [ActivityAction] = []
        for segment in segments(of: command.lowercased()) {
            if isE2E(segment) {
                found.append(.ranE2ETests)
            } else if isTest(segment) {
                found.append(.ranTests)
            }
            if isScreenshot(segment) { found.append(.tookScreenshots(count: segment.contains("screencapture") ? 1 : 0)) }
            if isBuild(segment) { found.append(.builtApp) }
        }
        var seen: Set<String> = []
        let unique = found.filter { seen.insert($0.key).inserted }
        return unique.isEmpty ? [.ranCommands(count: 1)] : unique
    }

    static func segments(of command: String) -> [String] {
        command.split(whereSeparator: { "\n;|&".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func isE2E(_ segment: String) -> Bool {
        segment.contains("playwright") || segment.contains("cypress") || segment.contains("npm run screenshots")
            || segment.contains("xcuitest") || segment.contains("uitests") || segment.contains("e2e")
    }

    static func isTest(_ segment: String) -> Bool {
        guard segment.contains("test") || segment.contains("jest") || segment.contains("rspec") else { return false }
        return segment.contains(Patterns.ShellActivity.testCommand)
            || segment.contains(Patterns.ShellActivity.jsTestCommand)
            || segment.contains(Patterns.ShellActivity.testRunner)
            || segment.contains(Patterns.ShellActivity.xcodebuildTest)
            || segment.contains(Patterns.ShellActivity.buildToolTest)
    }

    static func isScreenshot(_ segment: String) -> Bool {
        segment.contains("screencapture") || segment.contains("npm run screenshots")
    }

    static func isBuild(_ segment: String) -> Bool {
        guard segment.contains("build") || segment.contains("xcodegen") else { return false }
        return segment.contains(Patterns.ShellActivity.xcodebuild) && !segment.contains(Patterns.ShellActivity.testWord)
            || segment.contains(Patterns.ShellActivity.buildCommand)
            || segment.contains(Patterns.ShellActivity.jsBuildCommand)
            || segment.contains(Patterns.ShellActivity.xcodegen)
    }

    static func displayName(ofTool name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        let last = name.components(separatedBy: "__").last ?? name
        return last.replacingOccurrences(of: "_", with: " ")
    }
}

public struct ActivityToolCall: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var target: String
    public var isError: Bool
    public var isFinished: Bool
    public var actionKeys: [String]

    public init(id: String, name: String, target: String, isError: Bool, isFinished: Bool, actionKeys: [String]) {
        self.id = id
        self.name = name
        self.target = target
        self.isError = isError
        self.isFinished = isFinished
        self.actionKeys = actionKeys
    }

    static let targetLimit = 400

    init(_ tool: ToolActivity, root: String?, actions: [ActivityAction]) {
        let target = tool.target(relativeTo: root)
        self.init(
            id: tool.id, name: tool.name,
            target: target.count > Self.targetLimit ? String(target.prefix(Self.targetLimit)) + "…" : target,
            isError: tool.isError, isFinished: tool.isFinished, actionKeys: actions.map(\.key)
        )
    }
}

public struct TaskActivityLine: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var agentId: Int64
    public var agentName: String
    public var role: String
    public var startedAt: Date
    public var updatedAt: Date
    public var isRunning: Bool
    public var failureCount: Int
    public var actions: [ActivityAction]
    public var tools: [ActivityToolCall]

    public init(
        id: String, agentId: Int64, agentName: String, role: String, startedAt: Date, updatedAt: Date,
        isRunning: Bool, failureCount: Int, actions: [ActivityAction], tools: [ActivityToolCall]
    ) {
        self.id = id
        self.agentId = agentId
        self.agentName = agentName
        self.role = role
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.isRunning = isRunning
        self.failureCount = failureCount
        self.actions = actions
        self.tools = tools
    }

    public var summary: String { actions.map(\.label).joined(separator: " · ") }

    public func tools(for action: ActivityAction) -> [ActivityToolCall] {
        tools.filter { $0.actionKeys.contains(action.key) }
    }
}

public struct AgentTranscript: Sendable, Hashable {
    public var agentId: Int64
    public var agentName: String
    public var role: String
    public var root: String?
    public var isWorking: Bool
    public var tools: [ToolActivity]

    public init(agentId: Int64, agentName: String, role: String, root: String? = nil, isWorking: Bool, tools: [ToolActivity]) {
        self.agentId = agentId
        self.agentName = agentName
        self.role = role
        self.root = root
        self.isWorking = isWorking
        self.tools = tools
    }

    public init(agent: Agent, isWorking: Bool, tools: [ToolActivity]) {
        self.init(
            agentId: agent.id ?? -1, agentName: AgentNaming.displayName(of: agent), role: agent.role,
            root: agent.worktreePath, isWorking: isWorking, tools: tools
        )
    }
}

public enum TaskActivity {
    private static let kindRank = Dictionary(uniqueKeysWithValues: ActivityKind.allCases.enumerated().map { ($1, $0) })

    public static func lines(chat: Chat, messages: [ChatMessage], transcripts: [AgentTranscript]) -> [TaskActivityLine] {
        let cuts = messages.filter { $0.kind != .permission }.map(\.createdAt).sorted()
        return lines(chat: chat, cuts: cuts, transcripts: transcripts)
    }

    static func lines(chat: Chat, cuts: [Date], transcripts: [AgentTranscript]) -> [TaskActivityLine] {
        return transcripts.flatMap { lines(for: $0, cuts: cuts) }.sorted { ($0.startedAt, $0.agentId) < ($1.startedAt, $1.agentId) }
    }

    static func lines(for transcript: AgentTranscript, cuts: [Date]) -> [TaskActivityLine] {
        let tools = transcript.tools
            .filter { ToolKind(name: $0.name) != .todo && $0.startedAt != nil }
            .sorted { $0.startedAt! < $1.startedAt! }
        var stretches: [(index: Int, tools: [ToolActivity])] = []
        var cutIndex = 0
        for tool in tools {
            while cutIndex < cuts.count && cuts[cutIndex] <= tool.startedAt! { cutIndex += 1 }
            if stretches.last?.index == cutIndex {
                stretches[stretches.count - 1].tools.append(tool)
            } else {
                stretches.append((cutIndex, [tool]))
            }
        }
        return stretches.enumerated().map { position, stretch in
            let isNewestTurn = position == stretches.count - 1 && stretch.index == cuts.count
            return line(stretch.tools, of: transcript, stretch: stretch.index, isRunning: transcript.isWorking && isNewestTurn)
        }
    }

    static func line(_ tools: [ToolActivity], of transcript: AgentTranscript, stretch: Int, isRunning: Bool) -> TaskActivityLine {
        let classified = tools.map { ($0, ActivityClassifier.actions(for: $0)) }
        let started = tools.compactMap(\.startedAt).min() ?? .distantPast
        let updated = tools.compactMap { $0.finishedAt ?? $0.startedAt }.max() ?? started
        let runningKeys = isRunning ? Set(classified.filter { !$0.0.isFinished }.flatMap { $0.1.map(\.key) }) : []
        return TaskActivityLine(
            id: "activity-\(transcript.agentId)-\(stretch)",
            agentId: transcript.agentId,
            agentName: transcript.agentName,
            role: transcript.role,
            startedAt: started,
            updatedAt: updated,
            isRunning: isRunning,
            failureCount: tools.filter(\.isError).count,
            actions: merged(classified.flatMap(\.1), running: runningKeys),
            tools: classified.map { ActivityToolCall($0.0, root: transcript.root, actions: $0.1) }
        )
    }

    public static func merged(_ actions: [ActivityAction], running: Set<String> = []) -> [ActivityAction] {
        var order: [String] = []
        var groups: [String: [ActivityAction]] = [:]
        for action in actions {
            if groups[action.key] == nil { order.append(action.key) }
            groups[action.key, default: []].append(action)
        }
        return order.compactMap { groups[$0].flatMap(merge) }
            .enumerated()
            .sorted { sortKey($0.element, $0.offset, running) < sortKey($1.element, $1.offset, running) }
            .map(\.element)
    }

    private static func sortKey(_ action: ActivityAction, _ offset: Int, _ running: Set<String>) -> (Int, Int, Int) {
        (running.contains(action.key) ? 1 : 0, kindRank[action.kind] ?? 0, offset)
    }

    static func merge(_ group: [ActivityAction]) -> ActivityAction? {
        guard let first = group.first else { return nil }
        let total = group.reduce(0) { $0 + $1.count }
        switch first {
        case .edited: return .edited(files: uniqueFiles(group))
        case .read: return .read(files: uniqueFiles(group))
        case .ranTests, .ranE2ETests, .builtApp: return first
        case .tookScreenshots: return .tookScreenshots(count: total)
        case .checkedScreenshots: return .checkedScreenshots(count: total)
        case .searched: return .searched(count: total)
        case .fetchedWeb: return .fetchedWeb(count: total)
        case .ranCommands: return .ranCommands(count: total)
        case .other(let name, _): return .other(name: name, count: total)
        }
    }

    static func uniqueFiles(_ group: [ActivityAction]) -> [String] {
        var seen: Set<String> = []
        return group.flatMap { action -> [String] in
            switch action {
            case .edited(let files), .read(let files): files
            default: []
            }
        }.filter { seen.insert($0).inserted }
    }
}

public struct ToolLog: Sendable, Hashable {
    private static let filePathKeys = ["file_path", "notebook_path", "Path", "TargetFile", "AbsolutePath"]
    private static let isoFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoWhole = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    public private(set) var tools: [ToolActivity] = []
    public private(set) var revision: UInt64 = 0
    private var index: [String: Int] = [:]
    private var lastSeen: Date?

    public init(fallbackDate: Date? = nil) {
        lastSeen = fallbackDate
    }

    public init(lines: some Sequence<String>, fallbackDate: Date? = nil) {
        self.init(fallbackDate: fallbackDate)
        append(lines)
    }

    public mutating func append(_ lines: some Sequence<String>) {
        for line in lines { append(line) }
    }

    public mutating func append(_ line: String) {
        guard Self.mayAffectToolLog(line) else { return }
        append(lineData: Data(line.utf8))
    }

    mutating func append(lineData: Data) {
        guard Self.mayAffectToolLog(lineData) else { return }
        guard let wire = try? JSONDecoder().decode(WireLine.self, from: lineData) else { return }
        let date = Self.timestamp(string: wire.timestamp, epoch: wire.at) ?? lastSeen

        if wire.type == nil, let event = wire.event {
            switch event {
            case "init", "result":
                if let date { lastSeen = date }
            case "step_update":
                guard let update = wire.stepUpdate, let stepType = update.stepType else { return }
                if let date { lastSeen = date }
                guard stepType == "tool" else { return }
                let stepIndex = update.stepIndex ?? 0
                let state = update.state ?? ""
                let name = update.toolInfo?.name ?? update.toolName ?? "tool"
                let input = update.toolInfo?.parameters ?? .object([:])
                let toolID = "agy-step-\(stepIndex)"
                index[toolID] = tools.count
                tools.append(ToolActivity(id: toolID, name: name, input: input, isError: false, startedAt: date, parentToolUseID: nil))
                revision &+= 1
                if state == "DONE" {
                    let isError = update.toolInfo?.error?.message != nil
                    tools[tools.count - 1].result = ""
                    tools[tools.count - 1].isError = isError
                    tools[tools.count - 1].finishedAt = date
                    revision &+= 1
                }
            default:
                break
            }
            return
        }

        guard let type = wire.type else { return }
        switch type {
        case "assistant":
            if let date { lastSeen = date }
            guard wire.isApiErrorMessage != true, let blocks = wire.message?.blocks else { return }
            let parent = wire.parentToolUseID
            for block in blocks where block.type == "tool_use" {
                guard let id = block.id, let name = block.name else { continue }
                index[id] = tools.count
                tools.append(ToolActivity(id: id, name: name, input: block.input, isError: false, startedAt: date, parentToolUseID: parent))
                revision &+= 1
            }
        case "user":
            if let date { lastSeen = date }
            guard let blocks = wire.message?.blocks else { return }
            for block in blocks where block.type == "tool_result" {
                guard let toolUseID = block.toolUseID, let position = index[toolUseID] else { continue }
                tools[position].result = ""
                tools[position].isError = block.isError
                tools[position].finishedAt = date
                revision &+= 1
            }
        case "system", "result", "saturn", "stream_event":
            if let date { lastSeen = date }
        default:
            break
        }
    }

    private static let markerToolUse = Data("\"tool_use\"".utf8)
    private static let markerToolResult = Data("\"tool_result\"".utf8)
    private static let markerStepUpdate = Data("\"step_update\"".utf8)
    private static let markerTimestamp = Data("\"timestamp\"".utf8)
    private static let markerAt = Data("\"at\"".utf8)

    private static func mayAffectToolLog(_ line: String) -> Bool {
        line.contains("\"tool_use\"") || line.contains("\"tool_result\"") || line.contains("\"step_update\"")
            || line.contains("\"timestamp\"") || line.contains("\"at\"")
    }

    private static func mayAffectToolLog(_ data: Data) -> Bool {
        data.range(of: markerToolUse) != nil
            || data.range(of: markerToolResult) != nil
            || data.range(of: markerStepUpdate) != nil
            || data.range(of: markerTimestamp) != nil
            || data.range(of: markerAt) != nil
    }

    static func timestamp(string: String?, epoch: Double?) -> Date? {
        if let text = string {
            if let fast = parseISO8601UTC(text) { return fast }
            if text.contains(".") {
                return (try? isoFractional.parse(text)) ?? (try? isoWhole.parse(text))
            }
            return (try? isoWhole.parse(text)) ?? (try? isoFractional.parse(text))
        }
        return epoch.map(Date.init(timeIntervalSince1970:))
    }

    static func timestamp(of line: String) -> Date? {
        guard line.contains("\"timestamp\"") || line.contains("\"at\""),
              let wire = try? JSONDecoder().decode(TimestampOnly.self, from: Data(line.utf8)) else { return nil }
        return timestamp(string: wire.timestamp, epoch: wire.at)
    }

    // Fast path for standard UTC ISO-8601 strings ("YYYY-MM-DDTHH:MM:SSZ" or with fractional seconds)
    private static func parseISO8601UTC(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count >= 20, bytes[bytes.count - 1] == 0x5A, // 'Z'
              bytes[4] == 0x2D, bytes[7] == 0x2D, // '-'
              (bytes[10] == 0x54 || bytes[10] == 0x74), // 'T'/'t'
              bytes[13] == 0x3A, bytes[16] == 0x3A else { return nil }
        func digits(_ start: Int, _ len: Int) -> Int? {
            var value = 0
            for i in start..<(start + len) {
                let b = bytes[i]
                guard b >= 0x30 && b <= 0x39 else { return nil }
                value = value * 10 + Int(b - 0x30)
            }
            return value
        }
        guard let year = digits(0, 4), let month = digits(5, 2), let day = digits(8, 2),
              let hour = digits(11, 2), let minute = digits(14, 2), let second = digits(17, 2),
              month >= 1, month <= 12, day >= 1, day <= 31, hour < 24, minute < 60, second <= 60 else { return nil }
        var frac = 0.0
        if bytes.count > 20 {
            guard bytes[19] == 0x2E else { return nil } // '.'
            var scale = 0.1
            for i in 20..<(bytes.count - 1) {
                let b = bytes[i]
                guard b >= 0x30 && b <= 0x39 else { return nil }
                frac += Double(b - 0x30) * scale
                scale *= 0.1
            }
        }
        // Civil date to days since 1970-01-01 (Howard Hinnant's algorithm)
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        let seconds = Double(days) * 86400.0 + Double(hour * 3600 + minute * 60 + second) + frac
        return Date(timeIntervalSince1970: seconds)
    }

    private struct TimestampOnly: Decodable {
        var timestamp: String?
        var at: Double?
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { self.stringValue = String(intValue); self.intValue = intValue }
        init(_ key: String) { self.stringValue = key }
    }

    private static func summaryKey(for toolName: String) -> String? {
        switch toolName {
        case "Bash", "Monitor": "command"
        case "TaskStop": "task_id"
        case "run_command": "CommandLine"
        case "Grep", "Glob": "pattern"
        case "grep_search": "Query"
        case "find_by_name": "Pattern"
        case "WebFetch": "url"
        case "read_url_content": "Url"
        case "WebSearch", "search_web": "query"
        case "Task", "Agent": "description"
        default: nil
        }
    }

    private static func decodeCompactInput<Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>, forKey key: Key, toolName: String
    ) -> JSONValue {
        guard let nested = try? container.nestedContainer(keyedBy: DynamicKey.self, forKey: key) else {
            return container.lenient(CappedJSONValue.self, forKey: key)?.value ?? .null
        }
        return decodeCompactInput(from: nested, toolName: toolName)
    }

    private static func decodeCompactInput(from nested: KeyedDecodingContainer<DynamicKey>, toolName: String) -> JSONValue {
        let summaryKey = summaryKey(for: toolName)
        var shown: [String: JSONValue] = [:]
        for key in filePathKeys + [summaryKey].compactMap(\.self) {
            shown[key] = nested.lenient(String.self, forKey: DynamicKey(key)).map(JSONValue.string)
        }
        guard shown.isEmpty, summaryKey == nil else { return .object(shown) }
        var object: [String: JSONValue] = [:]
        for key in nested.allKeys {
            if let value = try? nested.decode(CappedJSONValue.self, forKey: key) {
                object[key.stringValue] = value.value
            }
        }
        return .object(object)
    }

    private struct CappedJSONValue: Decodable {
        let value: JSONValue
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                value = .null
            } else if let bool = try? container.decode(Bool.self) {
                value = .bool(bool)
            } else if let num = try? container.decode(Double.self) {
                value = .number(num)
            } else if let str = try? container.decode(String.self) {
                value = .string(str.count > ActivityToolCall.targetLimit ? String(str.prefix(ActivityToolCall.targetLimit)) + "…" : str)
            } else if let arr = try? container.decode([CappedJSONValue].self) {
                value = .array(arr.map(\.value))
            } else if let obj = try? container.decode([String: CappedJSONValue].self) {
                value = .object(obj.mapValues(\.value))
            } else {
                value = .null
            }
        }
    }

    private struct WireLine: Decodable {
        var type: String?
        var event: String?
        var timestamp: String?
        var at: Double?
        var isApiErrorMessage: Bool?
        var parentToolUseID: String?
        var message: WireMessage?
        var stepUpdate: WireStepUpdate?

        enum CodingKeys: String, CodingKey {
            case type, event, timestamp, at, message
            case isApiErrorMessage = "is_api_error_message"
            case parentToolUseID = "parent_tool_use_id"
            case stepUpdate = "step_update"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = container.lenient(String.self, forKey: .type)
            event = container.lenient(String.self, forKey: .event)
            timestamp = container.lenient(String.self, forKey: .timestamp)
            at = container.lenient(Double.self, forKey: .at)
            isApiErrorMessage = container.lenient(Bool.self, forKey: .isApiErrorMessage)
            parentToolUseID = container.lenient(String.self, forKey: .parentToolUseID)
            message = container.lenient(WireMessage.self, forKey: .message)
            stepUpdate = container.lenient(WireStepUpdate.self, forKey: .stepUpdate)
        }
    }

    private struct WireMessage: Decodable {
        var blocks: [WireBlock]?

        enum CodingKeys: String, CodingKey { case content }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            blocks = try? container.decode([WireBlock].self, forKey: .content)
        }
    }

    private struct WireBlock: Decodable {
        var type: String?
        var id: String?
        var name: String?
        var input: JSONValue = .null
        var toolUseID: String?
        var isError = false

        enum CodingKeys: String, CodingKey {
            case type, id, name, input
            case toolUseID = "tool_use_id"
            case isError = "is_error"
        }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
            type = container.lenient(String.self, forKey: .type)
            switch type {
            case "tool_use":
                id = container.lenient(String.self, forKey: .id)
                name = container.lenient(String.self, forKey: .name)
                if let name {
                    input = ToolLog.decodeCompactInput(from: container, forKey: .input, toolName: name)
                }
            case "tool_result":
                toolUseID = container.lenient(String.self, forKey: .toolUseID)
                isError = container.lenient(Bool.self, forKey: .isError) ?? false
            default:
                break
            }
        }
    }

    private struct WireStepUpdate: Decodable {
        var stepType: String?
        var stepIndex: Int?
        var state: String?
        var toolName: String?
        var toolInfo: WireToolInfo?

        enum CodingKeys: String, CodingKey {
            case state
            case stepType = "step_type"
            case stepIndex = "step_index"
            case toolName = "tool_name"
            case toolInfo = "tool_info"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            stepType = container.lenient(String.self, forKey: .stepType)
            stepIndex = container.lenient(JSONValue.self, forKey: .stepIndex)?.int
            state = container.lenient(String.self, forKey: .state)
            toolName = container.lenient(String.self, forKey: .toolName)
            toolInfo = container.lenient(WireToolInfo.self, forKey: .toolInfo)
        }
    }

    private struct WireToolInfo: Decodable {
        var name: String?
        var parameters: JSONValue = .object([:])
        var error: WireToolError?

        enum CodingKeys: String, CodingKey { case name, parameters, error }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = container.lenient(String.self, forKey: .name)
            error = container.lenient(WireToolError.self, forKey: .error)
            if container.contains(.parameters) {
                parameters = ToolLog.decodeCompactInput(from: container, forKey: .parameters, toolName: name ?? "tool")
            }
        }
    }

    private struct WireToolError: Decodable {
        var message: String?
    }
}

private extension KeyedDecodingContainer {
    func lenient<Value: Decodable>(_ type: Value.Type, forKey key: Key) -> Value? {
        try? decode(type, forKey: key)
    }
}

extension ActivityAction: Codable {
    private enum CodingKeys: String, CodingKey { case kind, key, label, count, files, name }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let count = try container.decodeIfPresent(Int.self, forKey: .count) ?? 1
        let files = try container.decodeIfPresent([String].self, forKey: .files) ?? []
        switch try container.decode(ActivityKind.self, forKey: .kind) {
        case .edited: self = .edited(files: files)
        case .ranTests: self = .ranTests
        case .ranE2ETests: self = .ranE2ETests
        case .builtApp: self = .builtApp
        case .tookScreenshots: self = .tookScreenshots(count: count)
        case .checkedScreenshots: self = .checkedScreenshots(count: count)
        case .read: self = .read(files: files)
        case .searched: self = .searched(count: count)
        case .fetchedWeb: self = .fetchedWeb(count: count)
        case .ranCommands: self = .ranCommands(count: count)
        case .other: self = .other(name: try container.decodeIfPresent(String.self, forKey: .name) ?? "", count: count)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(key, forKey: .key)
        try container.encode(label, forKey: .label)
        try container.encode(count, forKey: .count)
        switch self {
        case .edited(let files), .read(let files): try container.encode(files, forKey: .files)
        case .other(let name, _): try container.encode(name, forKey: .name)
        default: break
        }
    }
}
