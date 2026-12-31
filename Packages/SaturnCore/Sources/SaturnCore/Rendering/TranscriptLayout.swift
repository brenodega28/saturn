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
    private final class MemoSlot: @unchecked Sendable {
        let entries: [TranscriptEntry]
        let baseAddress: UInt
        let count: Int
        let baseItems: [TranscriptItem]
        let latestTodos: [TodoItem]
        let baseSubagentIDs: Set<String>
        let baseOrphanParents: Set<String>
        let baseEntryIDs: Set<Int>
        let baseMaxID: Int
        let trailingGroupKind: ToolKind?
        let trailingGroupEntries: [(entry: TranscriptEntry, tool: ToolActivity)]
        let itemsBeforeTrailingGroup: Int

        let settledCount: Int
        let settledItems: [TranscriptItem]
        let settledSubagentIDs: Set<String>
        let settledOrphanParents: Set<String>
        let settledEntryIDs: Set<Int>
        let settledMaxID: Int

        init(
            entries: [TranscriptEntry],
            baseAddress: UInt,
            count: Int,
            baseItems: [TranscriptItem],
            latestTodos: [TodoItem],
            baseSubagentIDs: Set<String>,
            baseOrphanParents: Set<String>,
            baseEntryIDs: Set<Int>,
            baseMaxID: Int,
            trailingGroupKind: ToolKind?,
            trailingGroupEntries: [(entry: TranscriptEntry, tool: ToolActivity)],
            itemsBeforeTrailingGroup: Int,
            settledCount: Int,
            settledItems: [TranscriptItem],
            settledSubagentIDs: Set<String>,
            settledOrphanParents: Set<String>,
            settledEntryIDs: Set<Int>,
            settledMaxID: Int
        ) {
            self.entries = entries
            self.baseAddress = baseAddress
            self.count = count
            self.baseItems = baseItems
            self.latestTodos = latestTodos
            self.baseSubagentIDs = baseSubagentIDs
            self.baseOrphanParents = baseOrphanParents
            self.baseEntryIDs = baseEntryIDs
            self.baseMaxID = baseMaxID
            self.trailingGroupKind = trailingGroupKind
            self.trailingGroupEntries = trailingGroupEntries
            self.itemsBeforeTrailingGroup = itemsBeforeTrailingGroup
            self.settledCount = settledCount
            self.settledItems = settledItems
            self.settledSubagentIDs = settledSubagentIDs
            self.settledOrphanParents = settledOrphanParents
            self.settledEntryIDs = settledEntryIDs
            self.settledMaxID = settledMaxID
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
        let slot = cachedSlot(for: entries)
        guard let live else { return SplitItems(prefix: slot.baseItems, trailing: nil) }
        if live.id <= slot.baseMaxID && slot.baseEntryIDs.contains(live.id) {
            return SplitItems(prefix: slot.baseItems, trailing: nil)
        }
        if case .tool(let tool) = live.content {
            if let parent = tool.parentToolUseID,
               slot.baseSubagentIDs.contains(parent),
               parent != tool.id {
                return SplitItems(prefix: computeFull(entries, live: live), trailing: nil)
            }
            if ToolKind(name: tool.name) == .subagent, slot.baseOrphanParents.contains(tool.id) {
                return SplitItems(prefix: computeFull(entries, live: live), trailing: nil)
            }
        }
        switch live.content {
        case .thinking(let block) where block.isFinished && isBlank(block.text):
            return SplitItems(prefix: slot.baseItems, trailing: nil)
        case .assistant(let text) where !live.isStreaming && isBlank(text):
            return SplitItems(prefix: slot.baseItems, trailing: nil)
        case .tool(let tool) where tool.isFinished && ToolKind(name: tool.name).isGroupable:
            if slot.trailingGroupKind == ToolKind(name: tool.name), let combined = applyLive(live, to: slot) {
                return SplitItems(prefix: combined, trailing: nil)
            }
            return SplitItems(prefix: slot.baseItems, trailing: .entry(live))
        default:
            return SplitItems(prefix: slot.baseItems, trailing: .entry(live))
        }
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

        let addr = bufferAddress(entries)
        let count = entries.count
        let prefixSlot: MemoSlot? = memoCache.withLock { slots in
            slots.first { slot in
                slot.settledCount > 0 && count >= slot.settledCount
            }
        }
        if let slot = prefixSlot,
           entries.prefix(slot.settledCount).elementsEqual(slot.entries.prefix(slot.settledCount)),
           let built = buildFromSettledPrefix(entries, slot: slot) {
            store(built)
            return built
        }

        let built = buildSlot(for: entries, addr: addr)
        store(built)
        return built
    }

    public static func items(_ entries: [TranscriptEntry], live: TranscriptEntry? = nil) -> [TranscriptItem] {
        guard !entries.isEmpty || live != nil else { return [] }
        let slot = cachedSlot(for: entries)
        if let result = applyLive(live, to: slot) {
            return result
        }
        return computeFull(entries, live: live)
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

    private static func applyLive(_ live: TranscriptEntry?, to slot: MemoSlot) -> [TranscriptItem]? {
        guard let live else { return slot.baseItems }
        if live.id <= slot.baseMaxID && slot.baseEntryIDs.contains(live.id) {
            return slot.baseItems
        }
        if case .tool(let tool) = live.content {
            if let parent = tool.parentToolUseID,
               slot.baseSubagentIDs.contains(parent),
               parent != tool.id {
                return nil
            }
            if ToolKind(name: tool.name) == .subagent, slot.baseOrphanParents.contains(tool.id) {
                return nil
            }
        }
        switch live.content {
        case .thinking(let block) where block.isFinished && isBlank(block.text):
            return slot.baseItems
        case .assistant(let text) where !live.isStreaming && isBlank(text):
            return slot.baseItems
        case .tool(let tool) where tool.isFinished && ToolKind(name: tool.name).isGroupable:
            let kind = ToolKind(name: tool.name)
            if let trailingKind = slot.trailingGroupKind, trailingKind == kind {
                var result = Array(slot.baseItems.prefix(slot.itemsBeforeTrailingGroup))
                var tools = slot.trailingGroupEntries.map(\.tool)
                tools.append(tool)
                result.append(.group(ToolGroup(kind: kind, tools: tools, id: slot.trailingGroupEntries[0].entry.id)))
                return result
            }
            var result: [TranscriptItem] = []
            result.reserveCapacity(slot.baseItems.count + 1)
            result.append(contentsOf: slot.baseItems)
            result.append(.entry(live))
            return result
        default:
            var result: [TranscriptItem] = []
            result.reserveCapacity(slot.baseItems.count + 1)
            result.append(contentsOf: slot.baseItems)
            result.append(.entry(live))
            return result
        }
    }

    private static func buildFromSettledPrefix(_ entries: [TranscriptEntry], slot: MemoSlot) -> MemoSlot? {
        let tail = entries[slot.settledCount...]
        for entry in tail {
            if case .tool(let tool) = entry.content {
                if let parent = tool.parentToolUseID,
                   slot.settledSubagentIDs.contains(parent),
                   parent != tool.id {
                    return nil
                }
                if ToolKind(name: tool.name) == .subagent, slot.settledOrphanParents.contains(tool.id) {
                    return nil
                }
            }
        }
        var subagentIDs = slot.settledSubagentIDs
        for entry in tail {
            if case .tool(let tool) = entry.content, ToolKind(name: tool.name) == .subagent {
                subagentIDs.insert(tool.id)
            }
        }
        var orphanParents = slot.settledOrphanParents
        var children: [String: [TranscriptEntry]] = [:]
        var topLevel: [TranscriptEntry] = []
        topLevel.reserveCapacity(tail.count)
        for entry in tail {
            if case .tool(let tool) = entry.content,
               let parent = tool.parentToolUseID,
               parent != tool.id {
                if subagentIDs.contains(parent) {
                    children[parent, default: []].append(entry)
                } else {
                    orphanParents.insert(parent)
                    topLevel.append(entry)
                }
            } else {
                topLevel.append(entry)
            }
        }
        var visited = slot.settledSubagentIDs
        let (tailItems, trailingKind, trailingEntries, tailBeforeTrailing) = layoutWithTrailing(topLevel, children: children, visited: &visited)
        var baseItems = slot.settledItems
        baseItems.reserveCapacity(slot.settledItems.count + tailItems.count)
        baseItems.append(contentsOf: tailItems)

        var entryIDs = slot.settledEntryIDs
        var maxID = slot.settledMaxID
        for entry in tail {
            entryIDs.insert(entry.id)
            if entry.id > maxID { maxID = entry.id }
        }

        let (settledCount, settledItems, settledSubs, settledOrphans, settledIDs, settledMax) = computeSettled(
            entries: entries, baseItems: baseItems, existingSlot: slot,
            baseSubagentIDs: subagentIDs, baseOrphanParents: orphanParents, baseEntryIDs: entryIDs, baseMaxID: maxID,
            trailingEntriesEmpty: trailingEntries.isEmpty
        )
        return MemoSlot(
            entries: entries,
            baseAddress: bufferAddress(entries),
            count: entries.count,
            baseItems: baseItems,
            latestTodos: computeLatestTodos(in: entries),
            baseSubagentIDs: subagentIDs,
            baseOrphanParents: orphanParents,
            baseEntryIDs: entryIDs,
            baseMaxID: maxID,
            trailingGroupKind: trailingKind,
            trailingGroupEntries: trailingEntries,
            itemsBeforeTrailingGroup: slot.settledItems.count + tailBeforeTrailing,
            settledCount: settledCount,
            settledItems: settledItems,
            settledSubagentIDs: settledSubs,
            settledOrphanParents: settledOrphans,
            settledEntryIDs: settledIDs,
            settledMaxID: settledMax
        )
    }

    private static func buildSlot(for entries: [TranscriptEntry], addr: UInt) -> MemoSlot {
        var subagentIDs: Set<String> = []
        var entryIDs: Set<Int> = []
        entryIDs.reserveCapacity(entries.count)
        var maxID = Int.min
        for entry in entries {
            entryIDs.insert(entry.id)
            if entry.id > maxID { maxID = entry.id }
            if case .tool(let tool) = entry.content, ToolKind(name: tool.name) == .subagent {
                subagentIDs.insert(tool.id)
            }
        }
        var orphanParents: Set<String> = []
        var children: [String: [TranscriptEntry]] = [:]
        var topLevel: [TranscriptEntry] = []
        topLevel.reserveCapacity(entries.count)
        for entry in entries {
            if case .tool(let tool) = entry.content,
               let parent = tool.parentToolUseID,
               parent != tool.id {
                if subagentIDs.contains(parent) {
                    children[parent, default: []].append(entry)
                } else {
                    orphanParents.insert(parent)
                    topLevel.append(entry)
                }
            } else {
                topLevel.append(entry)
            }
        }
        var visited: Set<String> = []
        let (baseItems, trailingKind, trailingEntries, itemsBeforeTrailing) = layoutWithTrailing(topLevel, children: children, visited: &visited)
        let (settledCount, settledItems, settledSubs, settledOrphans, settledIDs, settledMax) = computeSettled(
            entries: entries, baseItems: baseItems, existingSlot: nil,
            baseSubagentIDs: subagentIDs, baseOrphanParents: orphanParents, baseEntryIDs: entryIDs, baseMaxID: maxID,
            trailingEntriesEmpty: trailingEntries.isEmpty
        )
        return MemoSlot(
            entries: entries,
            baseAddress: addr,
            count: entries.count,
            baseItems: baseItems,
            latestTodos: computeLatestTodos(in: entries),
            baseSubagentIDs: subagentIDs,
            baseOrphanParents: orphanParents,
            baseEntryIDs: entryIDs,
            baseMaxID: maxID,
            trailingGroupKind: trailingKind,
            trailingGroupEntries: trailingEntries,
            itemsBeforeTrailingGroup: itemsBeforeTrailing,
            settledCount: settledCount,
            settledItems: settledItems,
            settledSubagentIDs: settledSubs,
            settledOrphanParents: settledOrphans,
            settledEntryIDs: settledIDs,
            settledMaxID: settledMax
        )
    }

    private static func computeSettled(
        entries: [TranscriptEntry],
        baseItems: [TranscriptItem],
        existingSlot: MemoSlot?,
        baseSubagentIDs: Set<String>,
        baseOrphanParents: Set<String>,
        baseEntryIDs: Set<Int>,
        baseMaxID: Int,
        trailingEntriesEmpty: Bool
    ) -> (Int, [TranscriptItem], Set<String>, Set<String>, Set<Int>, Int) {
        if trailingEntriesEmpty, let last = entries.last, !last.isStreaming {
            var lastIsSafe = true
            switch last.content {
            case .tool(let tool) where !tool.isFinished || ToolKind(name: tool.name) == .subagent || ToolKind(name: tool.name).isGroupable:
                lastIsSafe = false
            case .thinking(let block) where !block.isFinished:
                lastIsSafe = false
            default:
                break
            }
            if lastIsSafe {
                return (entries.count, baseItems, baseSubagentIDs, baseOrphanParents, baseEntryIDs, baseMaxID)
            }
        }
        if let existingSlot {
            return (
                existingSlot.settledCount,
                existingSlot.settledItems,
                existingSlot.settledSubagentIDs,
                existingSlot.settledOrphanParents,
                existingSlot.settledEntryIDs,
                existingSlot.settledMaxID
            )
        }
        return (0, [], [], [], [], Int.min)
    }

    private static func computeFull(_ entries: [TranscriptEntry], live: TranscriptEntry?) -> [TranscriptItem] {
        var all = entries
        if let live, !entries.contains(where: { $0.id == live.id }) { all.append(live) }
        let subagentIDs = Set(all.compactMap { entry -> String? in
            guard case .tool(let tool) = entry.content, ToolKind(name: tool.name) == .subagent else { return nil }
            return tool.id
        })
        var children: [String: [TranscriptEntry]] = [:]
        var topLevel: [TranscriptEntry] = []
        topLevel.reserveCapacity(all.count)
        for entry in all {
            if case .tool(let tool) = entry.content, let parent = tool.parentToolUseID, subagentIDs.contains(parent), parent != tool.id {
                children[parent, default: []].append(entry)
            } else {
                topLevel.append(entry)
            }
        }
        var visited: Set<String> = []
        return layout(topLevel, children: children, visited: &visited)
    }

    private static func layout(_ entries: [TranscriptEntry], children: [String: [TranscriptEntry]], visited: inout Set<String>) -> [TranscriptItem] {
        layoutWithTrailing(entries, children: children, visited: &visited).items
    }

    private static func layoutWithTrailing(
        _ entries: [TranscriptEntry], children: [String: [TranscriptEntry]], visited: inout Set<String>
    ) -> (items: [TranscriptItem], trailingKind: ToolKind?, trailingEntries: [(entry: TranscriptEntry, tool: ToolActivity)], itemsBeforeTrailing: Int) {
        var items: [TranscriptItem] = []
        items.reserveCapacity(entries.count)
        var pending: [(entry: TranscriptEntry, tool: ToolActivity)] = []

        func flush() {
            if pending.count >= 2, let first = pending.first {
                items.append(.group(ToolGroup(kind: ToolKind(name: first.tool.name), tools: pending.map(\.tool), id: first.entry.id)))
            } else {
                for pair in pending { items.append(.entry(pair.entry)) }
            }
            pending.removeAll(keepingCapacity: true)
        }

        for entry in entries {
            switch entry.content {
            case .tool(let tool) where ToolKind(name: tool.name) == .subagent && visited.insert(tool.id).inserted:
                flush()
                let nested = layout(children[tool.id] ?? [], children: children, visited: &visited)
                items.append(nested.isEmpty ? .entry(entry) : .subagent(entry, children: nested))
            case .tool(let tool) where tool.isFinished && ToolKind(name: tool.name).isGroupable:
                if let first = pending.first, ToolKind(name: first.tool.name) != ToolKind(name: tool.name) { flush() }
                pending.append((entry, tool))
            case .thinking(let block) where block.isFinished && isBlank(block.text):
                continue
            case .assistant(let text) where !entry.isStreaming && isBlank(text):
                continue
            default:
                flush()
                items.append(.entry(entry))
            }
        }
        let beforeTrailing = items.count
        let trailingKind = pending.first.map { ToolKind(name: $0.tool.name) }
        let trailingEntries = pending
        flush()
        return (items, trailingKind, trailingEntries, beforeTrailing)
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
                isDuplicate = live.id <= slot.baseMaxID && slot.baseEntryIDs.contains(live.id)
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
