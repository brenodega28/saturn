import Foundation

@MainActor
public final class TaskActivityFeed {
    private struct Cursor {
        var generation: UInt64 = 0
        var offset: UInt64 = 0
        var pending = Data()
        var log: ToolLog
    }

    private struct AgentFingerprint: Equatable {
        let id: Int64
        let displayName: String
        let role: String
        let root: String?
        let isWorking: Bool
        let generation: UInt64
        let revision: UInt64
    }

    private struct TaskFingerprint: Equatable {
        let cuts: [Date]
        let agents: [AgentFingerprint]
    }

    private let database: AppDatabase
    private let paths: AppPaths
    private var cursors: [Int64: Cursor] = [:]
    private var published: [Int64: [TaskActivityLine]] = [:]
    private var fingerprints: [Int64: TaskFingerprint] = [:]
    private var watched: Set<Int64> = []
    private(set) var recomputationCount = 0

    public init(database: AppDatabase, paths: AppPaths) {
        self.database = database
        self.paths = paths
    }

    public func lines(taskId: Int64, working: Set<Int64>) throws -> [TaskActivityLine] {
        guard let chat = try database.task(id: taskId) else {
            published.removeValue(forKey: taskId)
            fingerprints.removeValue(forKey: taskId)
            return []
        }
        let agents = try agents(of: chat, taskId: taskId)
        let agentFingerprints = agents.map { agent -> AgentFingerprint in
            let (generation, revision) = advanceCursor(of: agent)
            return AgentFingerprint(
                id: agent.id ?? -1,
                displayName: AgentNaming.displayName(of: agent),
                role: agent.role,
                root: agent.worktreePath,
                isWorking: working.contains(agent.id ?? -1),
                generation: generation,
                revision: revision
            )
        }
        let cuts = try database.chatMessages(taskId: taskId)
            .filter { $0.kind != .permission }
            .map(\.createdAt)
            .sorted()
        let fingerprint = TaskFingerprint(cuts: cuts, agents: agentFingerprints)
        if fingerprints[taskId] == fingerprint, let cached = published[taskId] {
            return cached
        }
        let transcripts = agents.map { agent in
            let tools = agent.id.flatMap { cursors[$0]?.log.tools } ?? []
            return AgentTranscript(agent: agent, isWorking: working.contains(agent.id ?? -1), tools: tools)
        }
        recomputationCount += 1
        let lines = TaskActivity.lines(chat: chat, cuts: cuts, transcripts: transcripts)
        published[taskId] = lines
        fingerprints[taskId] = fingerprint
        return lines
    }

    private func agents(of chat: Chat, taskId: Int64) throws -> [Agent] {
        guard chat.isTask else {
            return try database.requestAgents(taskId: taskId).filter { $0.taskId == taskId && $0.ownsChat }
        }
        var seen: Set<Int64> = []
        return try (database.requestAgents(taskId: taskId) + database.spawnedAgents(taskId: taskId))
            .filter { $0.id.map { seen.insert($0).inserted } ?? false }
    }

    public func changes(working: Set<Int64>) -> [(taskId: Int64, lines: [TaskActivityLine])] {
        let active = Set(working.compactMap(taskID(ofAgent:)))
        defer { watched = active }
        return active.union(watched).sorted().compactMap { taskId in
            let before = published[taskId]
            let beforeFingerprint = fingerprints[taskId]
            guard let lines = try? lines(taskId: taskId, working: working) else { return nil }
            if before != nil, fingerprints[taskId] == beforeFingerprint { return nil }
            guard lines != before else { return nil }
            return (taskId, lines)
        }
    }

    func taskID(ofAgent id: Int64) -> Int64? {
        var next: Int64? = id
        for _ in 0..<4 {
            guard let agentID = next, let agent = try? database.agent(id: agentID) else { return nil }
            if let taskId = agent.taskId { return taskId }
            if let runId = agent.runId, let run = try? database.run(id: runId) { return run.taskId }
            next = agent.spawnedById
        }
        return nil
    }

    private func advanceCursor(of agent: Agent) -> (generation: UInt64, revision: UInt64) {
        guard let id = agent.id else { return (0, 0) }
        var cursor = cursors[id] ?? Cursor(log: ToolLog(fallbackDate: agent.createdAt))
        let url = paths.transcript(id)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value
        guard let size else {
            if cursor.offset > 0 {
                cursor = Cursor(generation: cursor.generation &+ 1, log: ToolLog(fallbackDate: agent.createdAt))
            }
            cursors[id] = cursor
            return (cursor.generation, cursor.log.revision)
        }
        if size == cursor.offset {
            cursors[id] = cursor
            return (cursor.generation, cursor.log.revision)
        }
        if size < cursor.offset {
            cursor = Cursor(generation: cursor.generation &+ 1, log: ToolLog(fallbackDate: agent.createdAt))
        }
        if size > cursor.offset, let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if (try? handle.seek(toOffset: cursor.offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty {
                cursor.offset += UInt64(data.count)
                cursor.pending.append(data)
                cursor.log.append(completeLines(in: &cursor.pending))
            }
        }
        cursors[id] = cursor
        return (cursor.generation, cursor.log.revision)
    }

    private func completeLines(in buffer: inout Data) -> [String] {
        guard let last = buffer.lastIndex(of: 0x0A) else { return [] }
        let complete = buffer[buffer.startIndex...last]
        buffer = Data(buffer[buffer.index(after: last)...])
        return complete.split(separator: 0x0A).map { String(decoding: $0, as: UTF8.self) }
    }
}
