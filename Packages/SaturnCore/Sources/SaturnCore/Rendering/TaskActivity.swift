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

    private nonisolated(unsafe) static let testCommand = /\b(swift|go|cargo|bun|mix|deno) test\b/
    private nonisolated(unsafe) static let jsTestCommand = /\b(npm|yarn|pnpm)( run)? test\b/
    private nonisolated(unsafe) static let testRunner = /\b(vitest|pytest|jest|rspec)\b/
    private nonisolated(unsafe) static let xcodebuildTest = /\bxcodebuild\b.*\btest\b/
    private nonisolated(unsafe) static let buildToolTest = /\b(make|gradle|\.\/gradlew) test\b/

    private nonisolated(unsafe) static let xcodebuild = /\bxcodebuild\b/
    private nonisolated(unsafe) static let testWord = /\btest\b/
    private nonisolated(unsafe) static let buildCommand = /\b(swift|cargo|go) build\b/
    private nonisolated(unsafe) static let jsBuildCommand = /\b(npm|yarn|pnpm)( run)? build\b/
    private nonisolated(unsafe) static let xcodegen = /\bxcodegen\b/

    static func isTest(_ segment: String) -> Bool {
        guard segment.contains("test") || segment.contains("jest") || segment.contains("rspec") else { return false }
        return segment.contains(testCommand)
            || segment.contains(jsTestCommand)
            || segment.contains(testRunner)
            || segment.contains(xcodebuildTest)
            || segment.contains(buildToolTest)
    }

    static func isScreenshot(_ segment: String) -> Bool {
        segment.contains("screencapture") || segment.contains("npm run screenshots")
    }

    static func isBuild(_ segment: String) -> Bool {
        guard segment.contains("build") || segment.contains("xcodegen") else { return false }
        return segment.contains(xcodebuild) && !segment.contains(testWord)
            || segment.contains(buildCommand)
            || segment.contains(jsBuildCommand)
            || segment.contains(xcodegen)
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
        guard chat.isTask else { return [] }
        let cuts = messages.filter { $0.kind != .permission }.map(\.createdAt).sorted()
        return lines(chat: chat, cuts: cuts, transcripts: transcripts)
    }

    static func lines(chat: Chat, cuts: [Date], transcripts: [AgentTranscript]) -> [TaskActivityLine] {
        guard chat.isTask else { return [] }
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
            line(stretch.tools, of: transcript, stretch: stretch.index, isRunning: transcript.isWorking && position == stretches.count - 1)
        }
    }

    static func line(_ tools: [ToolActivity], of transcript: AgentTranscript, stretch: Int, isRunning: Bool) -> TaskActivityLine {
        let classified = tools.map { ($0, ActivityClassifier.actions(for: $0)) }
        let started = tools.compactMap(\.startedAt).min() ?? .distantPast
        let updated = tools.compactMap { $0.finishedAt ?? $0.startedAt }.max() ?? started
        return TaskActivityLine(
            id: "activity-\(transcript.agentId)-\(stretch)",
            agentId: transcript.agentId,
            agentName: transcript.agentName,
            role: transcript.role,
            startedAt: started,
            updatedAt: updated,
            isRunning: isRunning,
            failureCount: tools.filter(\.isError).count,
            actions: merged(classified.flatMap(\.1)),
            tools: classified.map { ActivityToolCall($0.0, root: transcript.root, actions: $0.1) }
        )
    }

    public static func merged(_ actions: [ActivityAction]) -> [ActivityAction] {
        var order: [String] = []
        var groups: [String: [ActivityAction]] = [:]
        for action in actions {
            if groups[action.key] == nil { order.append(action.key) }
            groups[action.key, default: []].append(action)
        }
        return order.compactMap { groups[$0].flatMap(merge) }
            .enumerated()
            .sorted { (kindRank[$0.element.kind] ?? 0, $0.offset) < (kindRank[$1.element.kind] ?? 0, $1.offset) }
            .map(\.element)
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
        let events = ClaudeEvent.parse(line: line)
        guard !events.isEmpty else { return }
        let date = Self.timestamp(of: line) ?? lastSeen
        if let date { lastSeen = date }
        for event in events {
            switch event {
            case .toolCall(let call):
                index[call.id] = tools.count
                tools.append(ToolActivity(id: call.id, name: call.name, input: call.input, isError: false, startedAt: date, parentToolUseID: call.parentToolUseID))
                revision &+= 1
            case .toolResult(let result):
                guard let position = index[result.toolUseID] else { continue }
                tools[position].result = result.content
                tools[position].isError = result.isError
                tools[position].finishedAt = date
                revision &+= 1
            default:
                continue
            }
        }
    }

    static func timestamp(of line: String) -> Date? {
        guard line.contains("\"timestamp\"") || line.contains("\"at\""), let json = JSONValue.parse(line) else { return nil }
        if let text = json["timestamp"]?.string {
            return (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
                ?? (try? Date(text, strategy: .iso8601))
        }
        return json["at"]?.double.map(Date.init(timeIntervalSince1970:))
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
