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

    static let maxIdleTasks = 16

    private let database: AppDatabase
    private let paths: AppPaths
    private var cursors: [Int64: Cursor] = [:]
    private var published: [Int64: [TaskActivityLine]] = [:]
    private var fingerprints: [Int64: TaskFingerprint] = [:]
    private var taskAgents: [Int64: Set<Int64>] = [:]
    private var idleTaskOrder: [Int64] = []
    private var watched: Set<Int64> = []
    private(set) var recomputationCount = 0

    var cursorCount: Int { cursors.count }
    var cachedTaskCount: Int { published.count }

    public init(database: AppDatabase, paths: AppPaths) {
        self.database = database
        self.paths = paths
    }

    public func lines(taskId: Int64, working: Set<Int64>) throws -> [TaskActivityLine] {
        guard let chat = try database.task(id: taskId) else {
            evict(tasks: [taskId], keepingWorking: working, keepingTasks: watched)
            return []
        }
        let agents = try agents(of: chat, taskId: taskId)
        taskAgents[taskId] = Set(agents.compactMap(\.id))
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
            noteTaskAccess(taskId, working: working)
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
        noteTaskAccess(taskId, working: working)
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
        let previouslyWatched = watched
        let finished = previouslyWatched.subtracting(active)
        watched = active
        let updates = active.union(previouslyWatched).sorted().compactMap { taskId -> (taskId: Int64, lines: [TaskActivityLine])? in
            let before = published[taskId]
            let beforeFingerprint = fingerprints[taskId]
            guard let lines = try? lines(taskId: taskId, working: working) else { return nil }
            if before != nil, fingerprints[taskId] == beforeFingerprint { return nil }
            guard lines != before else { return nil }
            return (taskId, lines)
        }
        if !finished.isEmpty {
            evict(tasks: finished, keepingWorking: working, keepingTasks: active)
        }
        return updates
    }

    private func noteTaskAccess(_ taskId: Int64, working: Set<Int64>) {
        if watched.contains(taskId) {
            idleTaskOrder.removeAll { $0 == taskId }
            return
        }
        idleTaskOrder.removeAll { $0 == taskId }
        idleTaskOrder.append(taskId)
        if idleTaskOrder.count > Self.maxIdleTasks {
            let overflow = idleTaskOrder.count - Self.maxIdleTasks
            let toEvict = Set(idleTaskOrder.prefix(overflow))
            evict(tasks: toEvict, keepingWorking: working, keepingTasks: watched)
        }
    }

    private func evict(tasks: Set<Int64>, keepingWorking working: Set<Int64>, keepingTasks activeTasks: Set<Int64>) {
        var pinnedAgents = working
        for activeTask in activeTasks {
            if let ids = taskAgents[activeTask] {
                pinnedAgents.formUnion(ids)
            }
        }
        for (idleTask, ids) in taskAgents where !tasks.contains(idleTask) && !activeTasks.contains(idleTask) {
            pinnedAgents.formUnion(ids)
        }
        for taskId in tasks where !activeTasks.contains(taskId) {
            published.removeValue(forKey: taskId)
            fingerprints.removeValue(forKey: taskId)
            idleTaskOrder.removeAll { $0 == taskId }
            if let agentIDs = taskAgents.removeValue(forKey: taskId) {
                for agentID in agentIDs where !pinnedAgents.contains(agentID) {
                    cursors.removeValue(forKey: agentID)
                }
            }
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
            if (try? handle.seek(toOffset: cursor.offset)) != nil {
                let chunkSize = 256 * 1024
                while true {
                    let chunk = autoreleasepool { try? handle.read(upToCount: chunkSize) }
                    guard let chunk, !chunk.isEmpty else { break }
                    cursor.offset += UInt64(chunk.count)
                    cursor.pending.append(chunk)
                    autoreleasepool {
                        processCompleteLines(in: &cursor.pending, log: &cursor.log)
                    }
                }
            }
        }
        cursors[id] = cursor
        return (cursor.generation, cursor.log.revision)
    }

    private func processCompleteLines(in buffer: inout Data, log: inout ToolLog) {
        var lineStart = buffer.startIndex
        while let newline = buffer[lineStart...].firstIndex(of: 0x0A) {
            if newline > lineStart {
                log.append(lineData: Data(buffer[lineStart..<newline]))
            }
            lineStart = buffer.index(after: newline)
        }
        if lineStart > buffer.startIndex {
            buffer = lineStart < buffer.endIndex ? Data(buffer[lineStart...]) : Data()
        }
    }
}
