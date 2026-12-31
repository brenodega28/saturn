import Foundation

public struct ToolActivity: Sendable, Hashable {
    public let id: String
    public let name: String
    public let input: JSONValue
    public var result: String?
    public var isError: Bool
    public var startedAt: Date?
    public var finishedAt: Date?
    public var parentToolUseID: String?

    public var isFinished: Bool { result != nil }

    public var filePath: String? {
        input["file_path"]?.string
            ?? input["notebook_path"]?.string
            ?? input["Path"]?.string
            ?? input["TargetFile"]?.string
            ?? input["AbsolutePath"]?.string
    }

    public func target(relativeTo root: String?) -> String {
        if let path = filePath {
            return Self.relative(path, to: root)
        }
        switch name {
        case "Bash", "Monitor": return input["command"]?.string ?? ""
        case "TaskStop": return input["task_id"]?.string ?? ""
        case "run_command": return input["CommandLine"]?.string ?? ""
        case "Grep", "Glob": return input["pattern"]?.string ?? ""
        case "grep_search": return input["Query"]?.string ?? ""
        case "find_by_name": return input["Pattern"]?.string ?? ""
        case "WebFetch": return input["url"]?.string ?? ""
        case "read_url_content": return input["Url"]?.string ?? ""
        case "WebSearch", "search_web": return input["query"]?.string ?? ""
        case "Task", "Agent": return input["description"]?.string ?? ""
        default: return input == .null ? "" : input.compactJSON
        }
    }

    public var diff: [DiffLine]? {
        switch name {
        case "Edit":
            guard let old = input["old_string"]?.string, let new = input["new_string"]?.string else { return nil }
            return LineDiff.compute(old: old, new: new)
        case "edit_file":
            if let old = input["Target"]?.string, let new = input["Replacement"]?.string {
                return LineDiff.compute(old: old, new: new)
            }
            guard let edits = input["Edits"]?.array else { return nil }
            return edits.flatMap { edit in
                LineDiff.compute(old: edit["Target"]?.string ?? "", new: edit["Replacement"]?.string ?? "")
            }
        case "replace_file_content":
            guard let old = input["TargetContent"]?.string, let new = input["ReplacementContent"]?.string else { return nil }
            return LineDiff.compute(old: old, new: new)
        case "MultiEdit":
            guard let edits = input["edits"]?.array else { return nil }
            return edits.flatMap { edit in
                LineDiff.compute(old: edit["old_string"]?.string ?? "", new: edit["new_string"]?.string ?? "")
            }
        case "multi_replace_file_content":
            guard let chunks = input["ReplacementChunks"]?.array else { return nil }
            return chunks.flatMap { chunk in
                LineDiff.compute(old: chunk["TargetContent"]?.string ?? "", new: chunk["ReplacementContent"]?.string ?? "")
            }
        case "Write":
            guard let content = input["content"]?.string else { return nil }
            return LineDiff.compute(old: "", new: content)
        case "write_file":
            guard let content = input["Content"]?.string else { return nil }
            return LineDiff.compute(old: "", new: content)
        case "write_to_file":
            guard let content = input["CodeContent"]?.string else { return nil }
            return LineDiff.compute(old: "", new: content)
        default:
            return nil
        }
    }

    static func relative(_ path: String, to root: String?) -> String {
        guard let root, !root.isEmpty else { return path }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        for candidate in [prefix, "/private" + prefix] where path.hasPrefix(candidate) {
            return String(path.dropFirst(candidate.count))
        }
        return path
    }
}

public struct ThinkingBlock: Sendable, Hashable {
    public var text: String
    public var isFinished: Bool
    public var estimatedTokens: Int?
    public var startedAt: Date?
    public var finishedAt: Date?

    public init(text: String = "", isFinished: Bool = false, estimatedTokens: Int? = nil, startedAt: Date? = nil, finishedAt: Date? = nil) {
        self.text = text
        self.isFinished = isFinished
        self.estimatedTokens = estimatedTokens
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

public struct TranscriptEntry: Sendable, Hashable, Identifiable {
    public enum Content: Sendable, Hashable {
        case user(String)
        case assistant(String)
        case thinking(ThinkingBlock)
        case tool(ToolActivity)
        case notice(SaturnNotice, detail: String?)
        case interrupted
        case turnFinished(TurnResult)
    }

    public let id: Int
    public var content: Content
    public var isStreaming: Bool

    public init(id: Int, content: Content, isStreaming: Bool = false) {
        self.id = id
        self.content = content
        self.isStreaming = isStreaming
    }

    var isThinking: Bool {
        if case .thinking = content { true } else { false }
    }

    var isAssistant: Bool {
        if case .assistant = content { true } else { false }
    }
}

public struct Transcript: Sendable, Hashable {
    private var _entries: [TranscriptEntry] = []
    private var streamingBuffers: [Int: String] = [:]
    public private(set) var session: SessionInfo?
    public private(set) var lastContextTokens: Int = 0
    private var toolIndex: [String: Int] = [:]
    private var openBlocks: [Int: Int] = [:]
    private var awaitingFinal: [Int] = []
    private var liveIndex: Int?

    public init() {}

    public init(lines: some Sequence<String>) {
        for line in lines {
            for event in ClaudeEvent.parse(line: line) {
                apply(event, at: nil)
            }
        }
    }

    public var entries: [TranscriptEntry] {
        guard !streamingBuffers.isEmpty else { return _entries }
        var result = _entries
        for (index, buffered) in streamingBuffers where index < result.count {
            result[index] = applyingBuffer(buffered, to: result[index])
        }
        return result
    }

    public var liveEntry: TranscriptEntry? {
        guard let liveIndex, _entries[liveIndex].isStreaming else { return nil }
        if let buffered = streamingBuffers[liveIndex] {
            return applyingBuffer(buffered, to: _entries[liveIndex])
        }
        return _entries[liveIndex]
    }

    public mutating func apply(_ event: ClaudeEvent, now: Date = .now) {
        apply(event, at: now)
    }

    private mutating func apply(_ event: ClaudeEvent, at now: Date?) {
        switch event {
        case .sessionStarted(let info):
            if session?.sessionID != info.sessionID { lastContextTokens = 0 }
            session = info
        case .userMessage(let text):
            closeStreaming(at: now)
            if text.hasPrefix("[Request interrupted") {
                append(.interrupted)
            } else {
                append(.user(text))
            }
        case .assistantText(let text):
            finishThinking(at: now)
            if let index = takeAwaitingFinal(where: \.isAssistant) {
                settle(index, text: text, at: now)
            } else {
                append(.assistant(text))
            }
        case .thinking(let text):
            if let index = takeAwaitingFinal(where: \.isThinking) {
                settle(index, text: text, at: now)
            } else {
                append(.thinking(ThinkingBlock(text: text, isFinished: true, finishedAt: now)))
            }
        case .thinkingTokens(let tokens):
            let index = awaitingFinal.last { _entries[$0].isThinking }
                ?? (_entries.last?.isThinking == true ? _entries.count - 1 : nil)
                ?? startThinking(at: now)
            guard case .thinking(var block) = _entries[index].content else { return }
            block.estimatedTokens = tokens
            _entries[index].content = .thinking(block)
        case .messageStarted:
            settleOpenBlocks(at: now)
        case .thinkingStarted(let index):
            openBlocks[index] = openBlocks[index] ?? unboundThinking() ?? startThinking(at: now)
        case .assistantTextDelta(let index, let text):
            let entryIndex = openBlocks[index] ?? openTextBlock(index)
            extend(entryIndex, with: text)
        case .thinkingDelta(let index, let text):
            let entryIndex = openBlocks[index] ?? unboundThinking() ?? startThinking(at: now)
            openBlocks[index] = entryIndex
            extend(entryIndex, with: text)
        case .blockStopped(let index):
            guard let entryIndex = openBlocks.removeValue(forKey: index) else { return }
            settle(entryIndex, text: nil, at: now)
        case .messageStopped:
            closeStreaming(at: now)
        case .toolCall(let call):
            finishThinking(at: now)
            if let existing = toolIndex[call.id], case .tool(let current) = _entries[existing].content {
                _entries[existing].content = .tool(ToolActivity(
                    id: current.id, name: call.name, input: call.input == .null ? current.input : call.input,
                    result: current.result, isError: current.isError, startedAt: current.startedAt,
                    finishedAt: current.finishedAt, parentToolUseID: call.parentToolUseID ?? current.parentToolUseID
                ))
            } else {
                toolIndex[call.id] = _entries.count
                append(.tool(ToolActivity(id: call.id, name: call.name, input: call.input, result: nil, isError: false, startedAt: now, parentToolUseID: call.parentToolUseID)))
            }
        case .toolResult(let result):
            guard let index = toolIndex[result.toolUseID], case .tool(var tool) = _entries[index].content else { return }
            tool.result = result.content
            tool.isError = result.isError
            tool.finishedAt = now
            _entries[index].content = .tool(tool)
        case .turnCompleted(let result):
            closeStreaming(at: now)
            closeUnfinishedTools(at: now)
            append(.turnFinished(result))
        case .notice(let notice, let detail):
            closeStreaming(at: now)
            closeUnfinishedTools(at: now)
            append(.notice(notice, detail: detail))
        case .contextUsage(let tokens):
            lastContextTokens = tokens
        case .apiRetry, .apiError, .backgroundJobStarted, .backgroundJobEnded:
            break
        }
    }

    private mutating func startThinking(at now: Date?) -> Int {
        let index = append(.thinking(ThinkingBlock(startedAt: now)), isStreaming: true)
        awaitingFinal.append(index)
        liveIndex = index
        return index
    }

    private mutating func openTextBlock(_ block: Int) -> Int {
        let index = append(.assistant(""), isStreaming: true)
        awaitingFinal.append(index)
        openBlocks[block] = index
        liveIndex = index
        return index
    }

    private func unboundThinking() -> Int? {
        awaitingFinal.first { index in
            guard case .thinking(let block) = _entries[index].content else { return false }
            return !block.isFinished && !openBlocks.values.contains(index)
        }
    }

    private mutating func extend(_ index: Int, with delta: String) {
        guard _entries[index].isStreaming else { return }
        switch _entries[index].content {
        case .assistant, .thinking:
            streamingBuffers[index, default: ""].append(delta)
            liveIndex = index
        default:
            return
        }
    }

    private func applyingBuffer(_ buffered: String, to entry: TranscriptEntry) -> TranscriptEntry {
        var updated = entry
        switch entry.content {
        case .assistant(let base):
            updated.content = .assistant(base.isEmpty ? buffered : base + buffered)
        case .thinking(var block):
            block.text = block.text.isEmpty ? buffered : block.text + buffered
            updated.content = .thinking(block)
        default:
            break
        }
        return updated
    }

    private mutating func takeAwaitingFinal(where matches: (TranscriptEntry) -> Bool) -> Int? {
        guard let position = awaitingFinal.firstIndex(where: { matches(_entries[$0]) }) else { return nil }
        return awaitingFinal.remove(at: position)
    }

    private mutating func finishThinking(at now: Date?) {
        while let index = takeAwaitingFinal(where: \.isThinking) {
            settle(index, text: nil, at: now)
        }
    }

    private mutating func settleOpenBlocks(at now: Date?) {
        for index in openBlocks.values {
            settle(index, text: nil, at: now)
        }
        openBlocks.removeAll()
    }

    private mutating func closeStreaming(at now: Date?) {
        settleOpenBlocks(at: now)
        for index in awaitingFinal {
            settle(index, text: nil, at: now)
        }
        awaitingFinal.removeAll()
        if let liveIndex {
            settle(liveIndex, text: nil, at: now)
        }
    }

    private mutating func settle(_ index: Int, text: String?, at now: Date?) {
        _entries[index].isStreaming = false
        let buffered = streamingBuffers.removeValue(forKey: index)
        switch _entries[index].content {
        case .assistant(let base):
            if let text {
                _entries[index].content = .assistant(text)
            } else if let buffered {
                _entries[index].content = .assistant(base.isEmpty ? buffered : base + buffered)
            }
        case .thinking(var block):
            if let text {
                block.text = text
            } else if let buffered {
                block.text = block.text.isEmpty ? buffered : block.text + buffered
            }
            if !block.isFinished {
                block.isFinished = true
                block.finishedAt = now
            }
            _entries[index].content = .thinking(block)
        default:
            break
        }
        if liveIndex == index { liveIndex = nil }
    }

    private mutating func closeUnfinishedTools(at now: Date?) {
        for (id, index) in toolIndex {
            guard case .tool(var tool) = _entries[index].content, !tool.isFinished else { continue }
            tool.result = ""
            tool.isError = true
            tool.finishedAt = now
            _entries[index].content = .tool(tool)
            toolIndex[id] = nil
        }
    }

    @discardableResult
    private mutating func append(_ content: TranscriptEntry.Content, isStreaming: Bool = false) -> Int {
        _entries.append(TranscriptEntry(id: _entries.count, content: content, isStreaming: isStreaming))
        return _entries.count - 1
    }
}

public struct DiffLine: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case context
        case added
        case removed
    }

    public let kind: Kind
    public let text: String
}

public enum LineDiff {
    static let maximumCells = 250_000

    public static func compute(old: String, new: String) -> [DiffLine] {
        let oldLines = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let newLines = new.isEmpty ? [] : new.components(separatedBy: "\n")
        guard oldLines.count * newLines.count <= maximumCells else {
            return oldLines.map { DiffLine(kind: .removed, text: $0) } + newLines.map { DiffLine(kind: .added, text: $0) }
        }

        let rows = oldLines.count
        let columns = newLines.count
        var lengths = [[Int]](repeating: [Int](repeating: 0, count: columns + 1), count: rows + 1)
        for i in stride(from: rows - 1, through: 0, by: -1) {
            for j in stride(from: columns - 1, through: 0, by: -1) {
                lengths[i][j] = oldLines[i] == newLines[j]
                    ? lengths[i + 1][j + 1] + 1
                    : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }

        var lines: [DiffLine] = []
        var i = 0
        var j = 0
        while i < rows || j < columns {
            if i < rows, j < columns, oldLines[i] == newLines[j] {
                lines.append(DiffLine(kind: .context, text: oldLines[i]))
                i += 1
                j += 1
            } else if i < rows, j == columns || lengths[i + 1][j] >= lengths[i][j + 1] {
                lines.append(DiffLine(kind: .removed, text: oldLines[i]))
                i += 1
            } else {
                lines.append(DiffLine(kind: .added, text: newLines[j]))
                j += 1
            }
        }
        return lines
    }
}
