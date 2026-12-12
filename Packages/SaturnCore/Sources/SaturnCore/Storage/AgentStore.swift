import Foundation
import GRDB

extension AppDatabase {
    public func agents(inProject projectId: Int64) throws -> [Agent] {
        try writer.read { db in
            try Agent
                .filter(Agent.Columns.projectId == projectId)
                .order(Agent.Columns.createdAt)
                .fetchAll(db)
        }
    }

    public func agent(id: Int64) throws -> Agent? {
        try writer.read { db in try Agent.fetchOne(db, id: id) }
    }

    @discardableResult
    public func insert(_ agent: Agent) throws -> Agent {
        try writer.write { db in
            var agent = agent
            try agent.insert(db)
            return agent
        }
    }

    public func save(_ agent: Agent) throws {
        try writer.write { db in try agent.update(db) }
    }

    public func deleteAgent(id: Int64) throws {
        _ = try writer.write { db in try Agent.deleteOne(db, id: id) }
    }

    public func record(_ usage: UsageEntry) throws {
        try writer.write { db in
            var usage = usage
            try usage.insert(db)
        }
    }

    public func runs(withIDs ids: [Int64]) throws -> [Run] {
        guard !ids.isEmpty else { return [] }
        return try writer.read { db in try Run.fetchAll(db, ids: ids) }
    }

    public func agentsQueuedOutsideRuns() throws -> [Agent] {
        try writer.read { db in
            try Agent
                .filter(Agent.Columns.status == AgentStatus.waiting.rawValue && Agent.Columns.runId == nil)
                .fetchAll(db)
        }
    }

    public func agentsWithLiveProcesses() throws -> [Agent] {
        try writer.read { db in
            try Agent.filter(Agent.Columns.status == AgentStatus.working.rawValue).fetchAll(db)
        }
    }

    public func workerAgents(taskId: Int64) throws -> [Agent] {
        let ownerId = try chatOwner(taskId: taskId)?.id
        var seen = Set<Int64>()
        return try (requestAgents(taskId: taskId) + spawnedAgents(taskId: taskId))
            .filter { agent in
                guard let id = agent.id, id != ownerId else { return false }
                return seen.insert(id).inserted
            }
            .sorted { ($0.id ?? 0) < ($1.id ?? 0) }
    }
}
