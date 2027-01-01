import Foundation
import os

public enum ToolKind: Sendable, Hashable {
    case shell
    case read
    case search
    case edit
    case webFetch
    case webSearch
    case subagent
    case todo
    case other(String)

    public init(name: String) {
        switch name {
        case "Bash", "BashOutput": self = .shell
        case "Read", "NotebookRead": self = .read
        case "Grep", "Glob", "LS": self = .search
        case "Edit", "MultiEdit", "Write", "NotebookEdit": self = .edit
        case "WebFetch": self = .webFetch
        case "WebSearch": self = .webSearch
        case "Task", "Agent": self = .subagent
        case "TodoWrite": self = .todo
        default: self = .other(name)
        }
    }

    public var isGroupable: Bool {
        switch self {
        case .subagent, .todo: false
        default: true
        }
    }
}

public struct ToolGroup: Sendable, Hashable, Identifiable {
    public let kind: ToolKind
    public let tools: [ToolActivity]
    public let id: Int

    public var failureCount: Int { tools.filter(\.isError).count }

    public var summary: String {
        let count = tools.count
        let files = Set(tools.compactMap(\.filePath)).count
        switch kind {
        case .shell: return "Ran \(count) command\(count == 1 ? "" : "s")"
        case .read: return "Read \(files) file\(files == 1 ? "" : "s")"
        case .search: return "Searched \(count) time\(count == 1 ? "" : "s")"
        case .edit: return "Edited \(files) file\(files == 1 ? "" : "s")"
        case .webFetch: return "Fetched \(count) page\(count == 1 ? "" : "s")"
        case .webSearch: return "Searched the web \(count) time\(count == 1 ? "" : "s")"
        case .subagent: return "Ran \(count) subagent\(count == 1 ? "" : "s")"
        case .todo: return "Updated the todo list \(count) time\(count == 1 ? "" : "s")"
        case .other(let name): return "Called \(name) \(count) time\(count == 1 ? "" : "s")"
        }
    }
}

public enum TranscriptItem: Sendable, Hashable, Identifiable {
    case entry(TranscriptEntry)
    case group(ToolGroup)
    case subagent(TranscriptEntry, children: [TranscriptItem])

    public var id: String {
        switch self {
        case .entry(let entry), .subagent(let entry, _): "entry-\(entry.id)"
        case .group(let group): "group-\(group.id)"
        }
    }
}

public enum TranscriptLayout {
    private struct ToolRun: Sendable {
        var calls: [(entry: TranscriptEntry, tool: ToolActivity)] = []

        var kind: ToolKind? { calls.first.map { ToolKind(name: $0.tool.name) } }

        func write(to items: inout [TranscriptItem]) {
            if calls.count >= 2, let kind {
                items.append(.group(ToolGroup(kind: kind, tools: calls.map(\.tool), id: calls[0].entry.id)))
            } else {
                for call in calls { items.append(.entry(call.entry)) }
            }
        }
    }

    private struct LayoutState: Sendable {
        var entryCount = 0
        var items: [TranscriptItem] = []
        var trailingRun = ToolRun()
        var itemsBeforeTrailingRun = 0
        var subagentIDs: Set<String> = []
        var orphanParents: Set<String> = []
        var entryIDs: Set<Int> = []
        var maxID = Int.min

        func contains(_ entry: TranscriptEntry) -> Bool {
            entry.id <= maxID && entryIDs.contains(entry.id)
        }

        func isRearranged(by entry: TranscriptEntry) -> Bool {
            guard case .tool(let tool) = entry.content else { return false }
            if let parent = tool.parentToolUseID, parent != tool.id, subagentIDs.contains(parent) { return true }
            return ToolKind(name: tool.name) == .subagent && orphanParents.contains(tool.id)
        }

        func extended(by tail: [TranscriptEntry]) -> LayoutState {
            var next = self
            next.entryCount += tail.count
            next.entryIDs.reserveCapacity(next.entryCount)
            for entry in tail {
                next.entryIDs.insert(entry.id)
                next.maxID = max(next.maxID, entry.id)
                if case .tool(let tool) = entry.content, ToolKind(name: tool.name) == .subagent {
                    next.subagentIDs.insert(tool.id)
                }
            }
            var children: [String: [TranscriptEntry]] = [:]
            var topLevel: [TranscriptEntry] = []
            topLevel.reserveCapacity(tail.count)
            for entry in tail {
                if case .tool(let tool) = entry.content,
                   let parent = tool.parentToolUseID,
                   parent != tool.id {
                    if next.subagentIDs.contains(parent) {
                        children[parent, default: []].append(entry)
                        continue
                    }
                    next.orphanParents.insert(parent)
                }
                topLevel.append(entry)
            }
            var visited: Set<String> = []
            next.trailingRun = layout(topLevel, children: children, visited: &visited, into: &next.items)
            next.itemsBeforeTrailingRun = next.items.count
            next.trailingRun.write(to: &next.items)
            return next
        }
    }

    private final class MemoSlot: Sendable {
        let entries: [TranscriptEntry]
        let baseAddress: UInt
        let latestTodos: [TodoItem]
        let settled: LayoutState
        let current: LayoutState

        var count: Int { entries.count }

        init(entries: [TranscriptEntry], extending settled: LayoutState) {
            self.entries = entries
            baseAddress = bufferAddress(entries)
            latestTodos = computeLatestTodos(in: entries)
            current = settled.extended(by: Array(entries[settled.entryCount...]))
            let isSettled = current.trailingRun.calls.isEmpty && entries.last.map(canSettle) == true
            self.settled = isSettled ? current : settled
        }
    }

    private static let memoCache = OSAllocatedUnfairLock<[MemoSlot]>(initialState: [])
    private static let maxSlots = 4

    public struct SplitItems: Sendable, Hashable {
        public let prefix: [TranscriptItem]
        public let trailing: TranscriptItem?

        public init(prefix: [TranscriptItem], trailing: TranscriptItem?) {
            self.prefix = prefix
            self.trailing = trailing
        }
    }

    /// Returns the settled prefix items (zero-copy CoW handle when `entries` is unchanged)
    /// plus an optional trailing live item when `live` appends cleanly at the end.
    public static func splitItems(_ entries: [TranscriptEntry], live: TranscriptEntry? = nil) -> SplitItems {
        guard !entries.isEmpty || live != nil else { return SplitItems(prefix: [], trailing: nil) }
        let current = cachedSlot(for: entries).current
        guard let live, !current.contains(live), !isHidden(live) else { return SplitItems(prefix: current.items, trailing: nil) }
        if current.isRearranged(by: live) {
            return SplitItems(prefix: LayoutState().extended(by: entries + [live]).items, trailing: nil)
        }
        if case .tool(let tool) = live.content, tool.isFinished, current.trailingRun.kind == ToolKind(name: tool.name) {
            var items = Array(current.items.prefix(current.itemsBeforeTrailingRun))
            var run = current.trailingRun
            run.calls.append((live, tool))
            run.write(to: &items)
            return SplitItems(prefix: items, trailing: nil)
        }
        return SplitItems(prefix: current.items, trailing: .entry(live))
    }

    private static func existingSlot(for entries: [TranscriptEntry]) -> MemoSlot? {
        let addr = bufferAddress(entries)
        let count = entries.count
        return memoCache.withLock { slots in
            if let idx = slots.firstIndex(where: { $0.baseAddress == addr && $0.count == count }) {
                let slot = slots[idx]
                if idx > 0 {
                    slots.remove(at: idx)
                    slots.insert(slot, at: 0)
                }
                return slot
            }
            return nil
        }
    }

    private static func cachedSlot(for entries: [TranscriptEntry]) -> MemoSlot {
        if let hit = existingSlot(for: entries) { return hit }

        let built = MemoSlot(entries: entries, extending: settledPrefix(of: entries))
        store(built)
        return built
    }

    private static func settledPrefix(of entries: [TranscriptEntry]) -> LayoutState {
        let candidate = memoCache.withLock { slots in
            slots.first { $0.settled.entryCount > 0 && entries.count >= $0.settled.entryCount }
        }
        guard let candidate else { return LayoutState() }
        let settled = candidate.settled
        guard entries.prefix(settled.entryCount).elementsEqual(candidate.entries.prefix(settled.entryCount)),
              !entries[settled.entryCount...].contains(where: settled.isRearranged) else { return LayoutState() }
        return settled
    }

    public static func items(_ entries: [TranscriptEntry], live: TranscriptEntry? = nil) -> [TranscriptItem] {
        let split = splitItems(entries, live: live)
        guard let trailing = split.trailing else { return split.prefix }
        var items: [TranscriptItem] = []
        items.reserveCapacity(split.prefix.count + 1)
        items.append(contentsOf: split.prefix)
        items.append(trailing)
        return items
    }

    private static func bufferAddress(_ entries: [TranscriptEntry]) -> UInt {
        entries.withUnsafeBufferPointer { buf in
            buf.baseAddress.map { UInt(bitPattern: $0) } ?? 0
        }
    }

    private static func store(_ slot: MemoSlot) {
        memoCache.withLock { slots in
            slots.removeAll { $0.baseAddress == slot.baseAddress && $0.count == slot.count }
            slots.insert(slot, at: 0)
            if slots.count > maxSlots { slots.removeLast() }
        }
    }

    private static func canSettle(_ last: TranscriptEntry) -> Bool {
        guard !last.isStreaming else { return false }
        switch last.content {
        case .tool(let tool):
            let kind = ToolKind(name: tool.name)
            return tool.isFinished && kind != .subagent && !kind.isGroupable
        case .thinking(let block): return block.isFinished
        default: return true
        }
    }

    private static func layout(
        _ entries: [TranscriptEntry], children: [String: [TranscriptEntry]], visited: inout Set<String>, into items: inout [TranscriptItem]
    ) -> ToolRun {
        items.reserveCapacity(items.count + entries.count)
        var run = ToolRun()

        func flush() {
            run.write(to: &items)
            run.calls.removeAll(keepingCapacity: true)
        }

        for entry in entries {
            switch entry.content {
            case .tool(let tool) where ToolKind(name: tool.name) == .subagent && visited.insert(tool.id).inserted:
                flush()
                var nested: [TranscriptItem] = []
                layout(children[tool.id] ?? [], children: children, visited: &visited, into: &nested).write(to: &nested)
                items.append(nested.isEmpty ? .entry(entry) : .subagent(entry, children: nested))
            case .tool(let tool) where tool.isFinished && ToolKind(name: tool.name).isGroupable:
                if run.kind != ToolKind(name: tool.name) { flush() }
                run.calls.append((entry, tool))
            default:
                guard !isHidden(entry) else { continue }
                flush()
                items.append(.entry(entry))
            }
        }
        return run
    }

    private static func isHidden(_ entry: TranscriptEntry) -> Bool {
        switch entry.content {
        case .thinking(let block): block.isFinished && isBlank(block.text)
        case .assistant(let text): !entry.isStreaming && isBlank(text)
        default: false
        }
    }

    @inline(__always)
    private static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains)
    }

    public static func activity(_ entries: [TranscriptEntry], live: TranscriptEntry? = nil) -> SessionActivity {
        let effectiveLive: TranscriptEntry?
        if let live {
            let isDuplicate: Bool
            if entries.isEmpty {
                isDuplicate = false
            } else if let slot = existingSlot(for: entries) {
                isDuplicate = slot.current.contains(live)
            } else {
                isDuplicate = entries.contains { $0.id == live.id }
            }
            effectiveLive = isDuplicate ? nil : live
        } else {
            effectiveLive = nil
        }

        guard let last = effectiveLive ?? entries.last else { return .working }
        switch last.content {
        case .assistant(let text) where last.isStreaming: return .replying(text)
        case .thinking(let block) where !block.isFinished: return .thinking(block)
        case .tool(let tool) where !tool.isFinished: return .tool(tool)
        default:
            if let effectiveLive {
                switch effectiveLive.content {
                case .user, .turnFinished, .notice, .interrupted: return .working
                default: break
                }
            }
            for entry in entries.reversed() {
                switch entry.content {
                case .tool(let tool) where !tool.isFinished: return .tool(tool)
                case .user, .turnFinished, .notice, .interrupted: return .working
                default: continue
                }
            }
            return .working
        }
    }

    public static func latestTodos(in entries: [TranscriptEntry]) -> [TodoItem] {
        guard !entries.isEmpty else { return [] }
        let addr = bufferAddress(entries)
        let count = entries.count
        if let cached = memoCache.withLock({ slots in
            slots.first(where: { $0.baseAddress == addr && $0.count == count })?.latestTodos
        }) {
            return cached
        }
        return computeLatestTodos(in: entries)
    }

    private static func computeLatestTodos(in entries: [TranscriptEntry]) -> [TodoItem] {
        for entry in entries.reversed() {
            if case .tool(let tool) = entry.content, ToolKind(name: tool.name) == .todo, tool.parentToolUseID == nil {
                return TodoItem.parse(tool.input)
            }
        }
        return []
    }
}

public enum SessionActivity: Sendable, Hashable {
    case working
    case replying(String)
    case thinking(ThinkingBlock)
    case tool(ToolActivity)
}

public struct TodoItem: Sendable, Hashable {
    public enum Status: String, Sendable, Hashable {
        case pending
        case inProgress = "in_progress"
        case completed
    }

    public var content: String
    public var activeForm: String?
    public var status: Status

    public init(content: String, activeForm: String? = nil, status: Status) {
        self.content = content
        self.activeForm = activeForm
        self.status = status
    }

    public static func parse(_ input: JSONValue) -> [TodoItem] {
        (input["todos"]?.array ?? []).compactMap { todo in
            guard let content = todo["content"]?.string, !content.isEmpty else { return nil }
            let status = todo["status"]?.string.flatMap(Status.init(rawValue:)) ?? .pending
            return TodoItem(content: content, activeForm: todo["activeForm"]?.string, status: status)
        }
    }
}

public enum ToolResultSummary {
    public static func exitCode(of tool: ToolActivity) -> Int? {
        guard let result = tool.result, let match = result.prefixMatch(of: /Exit code (\d+)/) else {
            return tool.isFinished && !tool.isError ? 0 : nil
        }
        return Int(match.1)
    }

    public static func shellOutput(of tool: ToolActivity) -> String {
        guard let result = tool.result else { return "" }
        guard let match = result.prefixMatch(of: /Exit code \d+\n?/) else { return result }
        return String(result[match.range.upperBound...])
    }

    public static func paths(in tool: ToolActivity) -> [String] {
        guard ToolKind(name: tool.name) == .search, !tool.isError, let result = tool.result else { return [] }
        var seen: Set<String> = []
        var paths: [String] = []
        for raw in result.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            guard !line.hasPrefix("Found "), !line.hasPrefix("No ") else { continue }
            let candidate: String
            if let match = line.firstMatch(of: /^(.+?):\d+(?::|$)/) {
                candidate = String(match.1)
            } else {
                candidate = line.trimmingCharacters(in: .whitespaces)
            }
            let looksLikePath = candidate.hasPrefix("/") || (!candidate.contains(" ") && (candidate.contains("/") || candidate.contains(".")))
            guard looksLikePath, !line.hasPrefix(" "), seen.insert(candidate).inserted else { continue }
            paths.append(candidate)
        }
        return paths
    }

    public static func countLabel(for tool: ToolActivity) -> String? {
        guard tool.isFinished, !tool.isError, let result = tool.result else { return nil }
        switch tool.name {
        case "Read":
            let lines = result.split(separator: "\n").filter { $0.firstMatch(of: /^\s*\d+(→|\t)/) != nil }.count
            return lines > 0 ? plural(lines, "line") : nil
        case "Glob":
            if result.hasPrefix("No files") { return "No files" }
            return plural(paths(in: tool).count, "file")
        case "Grep":
            if result.hasPrefix("No ") { return "No matches" }
            if let match = result.prefixMatch(of: /Found (\d+) (file|line|match|occurrence)/), let count = Int(match.1) {
                return plural(count, String(match.2) == "match" ? "match" : String(match.2))
            }
            let mode = tool.input["output_mode"]?.string
            if mode == "count" {
                let total = result.split(separator: "\n").compactMap { $0.split(separator: ":").last.flatMap { Int($0) } }.reduce(0, +)
                return plural(total, "match")
            }
            if mode == "content" {
                return plural(result.split(separator: "\n").filter { !$0.hasPrefix("--") }.count, "line")
            }
            return plural(paths(in: tool).count, "file")
        default:
            return nil
        }
    }

    static func plural(_ count: Int, _ noun: String) -> String {
        let suffix = noun.hasSuffix("ch") ? "es" : "s"
        return "\(count) \(noun)\(count == 1 ? "" : suffix)"
    }
}

public enum LiveFormat {
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes)m \(String(format: "%02d", total % 60))s" }
        return "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }

    public static func tokens(_ count: Int) -> String {
        if count < 1000 { return "\(count) token\(count == 1 ? "" : "s")" }
        let thousands = Double(count) / 1000
        let formatted = thousands < 10 ? String(format: "%.1f", thousands) : String(Int(thousands.rounded()))
        return "\(formatted.hasSuffix(".0") ? String(formatted.dropLast(2)) : formatted)k tokens"
    }
}

public struct CodeFileLocation: Sendable, Hashable {
    public let rootIndex: Int
    public let relativePath: String
}

public enum CodeFileLocator {
    public static func locate(_ path: String, cwd: String?, roots: [String]) -> CodeFileLocation? {
        let absolute: String
        if path.hasPrefix("/") {
            absolute = path
        } else if let cwd, !cwd.isEmpty {
            absolute = (cwd.hasSuffix("/") ? cwd : cwd + "/") + path
        } else {
            return nil
        }
        let target = normalized(absolute)
        var best: CodeFileLocation?
        var bestLength = -1
        for (index, root) in roots.enumerated() {
            let base = normalized(root)
            let prefix = base.hasSuffix("/") ? base : base + "/"
            guard target.hasPrefix(prefix), prefix.count > bestLength else { continue }
            let relative = String(target.dropFirst(prefix.count))
            guard !relative.isEmpty else { continue }
            best = CodeFileLocation(rootIndex: index, relativePath: relative)
            bestLength = prefix.count
        }
        return best
    }

    public static func displayPath(_ path: String, root: String?) -> String {
        guard path.hasPrefix("/"), let root, !root.isEmpty else { return path }
        let base = normalized(root)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        let target = normalized(path)
        return target.hasPrefix(prefix) ? String(target.dropFirst(prefix.count)) : path
    }

    static func normalized(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        return standardized.hasPrefix("/private/") ? String(standardized.dropFirst("/private".count)) : standardized
    }
}
