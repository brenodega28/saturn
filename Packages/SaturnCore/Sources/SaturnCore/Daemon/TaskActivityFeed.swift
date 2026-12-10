import Foundation

@MainActor
public final class TaskActivityFeed {
    private struct Cursor {
        var offset: UInt64 = 0
        var pending = Data()
        var log: ToolLog
    }

    private let database: AppDatabase
    private let paths: AppPaths
    private var cursors: [Int64: Cursor] = [:]
    private var published: [Int64: [TaskActivityLine]] = [:]
    private var watched: Set<Int64> = []

    public init(database: AppDatabase, paths: AppPaths) {
        self.database = database
        self.paths = paths
    }

    public func lines(taskId: Int64, working: Set<Int64>) throws -> [TaskActivityLine] {
        guard let chat = try database.task(id: taskId), chat.isTask else { return [] }
        var seen: Set<Int64> = []
        let agents = try (database.requestAgents(taskId: taskId) + database.spawnedAgents(taskId: taskId))
            .filter { $0.id.map { seen.insert($0).inserted } ?? false }
        let transcripts = agents.map { agent in
            AgentTranscript(agent: agent, isWorking: working.contains(agent.id ?? -1), tools: tools(of: agent))
        }
        let lines = TaskActivity.lines(chat: chat, messages: try database.leadMessages(taskId: taskId), transcripts: transcripts)
        published[taskId] = lines
        return lines
    }

    public func changes(working: Set<Int64>) -> [(taskId: Int64, lines: [TaskActivityLine])] {
        let active = Set(working.compactMap(taskID(ofAgent:)))
        defer { watched = active }
        return active.union(watched).sorted().compactMap { taskId in
            let before = published[taskId]
            guard let lines = try? lines(taskId: taskId, working: working), lines != before else { return nil }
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

    private func tools(of agent: Agent) -> [ToolActivity] {
        guard let id = agent.id else { return [] }
        var cursor = cursors[id] ?? Cursor(log: ToolLog(fallbackDate: agent.createdAt))
        let url = paths.transcript(id)
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            if size < cursor.offset { cursor = Cursor(log: ToolLog(fallbackDate: agent.createdAt)) }
            if size > cursor.offset, (try? handle.seek(toOffset: cursor.offset)) != nil, let data = try? handle.readToEnd() {
                cursor.offset += UInt64(data.count)
                cursor.pending.append(data)
                cursor.log.append(completeLines(in: &cursor.pending))
            }
        }
        cursors[id] = cursor
        return cursor.log.tools
    }

    private func completeLines(in buffer: inout Data) -> [String] {
        guard let last = buffer.lastIndex(of: 0x0A) else { return [] }
        let complete = buffer[buffer.startIndex...last]
        buffer = Data(buffer[buffer.index(after: last)...])
        return complete.split(separator: 0x0A).map { String(decoding: $0, as: UTF8.self) }
    }
}
