import Foundation
import GRDB

public enum IdleCleanupPolicy {
    public static let finishedRunStatuses: Set<RunStatus> = [.succeeded, .failed, .cancelled]

    public static func isDue(
        _ agent: Agent,
        minutes: Int,
        activeRunIDs: Set<Int64>,
        busyAgentIDs: Set<Int64>,
        now: Date
    ) -> Bool {
        guard minutes > 0, agent.status == .idle, !agent.isPinned, agent.archivedAt == nil, agent.taskId == nil else { return false }
        if let id = agent.id, busyAgentIDs.contains(id) { return false }
        if let runId = agent.runId, activeRunIDs.contains(runId) { return false }
        return now.timeIntervalSince(agent.updatedAt) >= TimeInterval(minutes * 60)
    }

    public static func summary(minutes: Int) -> String {
        guard minutes > 0 else { return "Kept until you delete them" }
        return "Removed after \(minutes) minute\(minutes == 1 ? "" : "s") unless pinned"
    }
}

@MainActor
public final class IdleCleanupScheduler {
    public let runtime: AgentRuntime
    public var gitProvider: @MainActor () -> GitClient?
    public var interval: Duration
    public var willRemoveWorktree: @MainActor (URL) async -> Void = { _ in }
    private var loop: Task<Void, Never>?

    public init(runtime: AgentRuntime, interval: Duration = .seconds(60), gitProvider: @escaping @MainActor () -> GitClient? = { nil }) {
        self.runtime = runtime
        self.interval = interval
        self.gitProvider = gitProvider
    }

    public var isRunning: Bool { loop != nil }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.interval else { return }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await self?.sweep()
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    @discardableResult
    public func sweep(now: Date = .now) async -> [Int64] {
        guard let projects = try? runtime.database.openProjects() else { return [] }
        var archived: [Int64] = []
        for project in projects {
            guard let projectId = project.id, project.settings.idleCleanupMinutes > 0,
                  !project.isRemote, let git = gitProvider() else { continue }
            for session in dueSessions(in: projectId, minutes: project.settings.idleCleanupMinutes, now: now) {
                if await runtime.archiveIdleAgent(session, in: project, git: git, now: now, willRemoveWorktree: willRemoveWorktree) {
                    archived.append(session.id)
                }
            }
        }
        runtime.evictIdleSessions()
        return archived
    }

    func dueSessions(in projectId: Int64, minutes: Int, now: Date) -> [AgentSession] {
        guard minutes > 0 else { return [] }
        let cutoff = now.addingTimeInterval(-TimeInterval(minutes * 60))
        let candidates: [Agent] = (try? runtime.database.writer.read { db in
            try Agent
                .filter(Agent.Columns.projectId == projectId)
                .filter(Agent.Columns.status == AgentStatus.idle.rawValue)
                .filter(Column("isPinned") == false)
                .filter(Column("archivedAt") == nil)
                .filter(Column("taskId") == nil)
                .filter(Column("updatedAt") <= cutoff)
                .order(Agent.Columns.createdAt)
                .fetchAll(db)
        }) ?? []
        guard !candidates.isEmpty else { return [] }
        let runIDs = Array(Set(candidates.compactMap(\.runId)))
        let activeRunIDs = Set(((try? runtime.database.runs(withIDs: runIDs)) ?? [])
            .filter { !IdleCleanupPolicy.finishedRunStatuses.contains($0.status) }
            .compactMap(\.id))
        let busy = Set(
            runtime.loadedSessions
                .filter { $0.agent.projectId == projectId && ($0.isRunning || $0.isQueued || $0.isStopping) }
                .map(\.id)
        ).union(runtime.settingUp)
        return candidates.compactMap { candidate in
            let current = candidate.id.flatMap { runtime.loadedSession(id: $0)?.agent } ?? candidate
            guard IdleCleanupPolicy.isDue(current, minutes: minutes, activeRunIDs: activeRunIDs, busyAgentIDs: busy, now: now) else {
                return nil
            }
            return runtime.session(for: current)
        }
    }
}

extension AgentRuntime {
    public func archiveIdleAgent(
        _ session: AgentSession, in project: Project, git: GitClient, now: Date = .now,
        willRemoveWorktree: @MainActor (URL) async -> Void = { _ in }
    ) async -> Bool {
        if let path = session.agent.worktreeURL, (try? await project.fileSystem.fileExists(path)) == true {
            let manager = WorktreeManager(project: project, git: git)
            let resolve: (URL) -> String = { realPath(of: $0) }
            let target = resolve(path)
            if let worktree = try? await manager.list().first(where: { resolve($0.path) == target }) {
                guard let status = try? await git.run(["status", "--porcelain"], in: path),
                      status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
                await willRemoveWorktree(path)
                do {
                    try await manager.remove(worktree, force: false, deleteBranch: false)
                } catch {
                    return false
                }
            }
        }
        guard !session.isRunning, !session.isQueued, session.agent.status == .idle else { return false }
        let branch = session.agent.branch.map { " Branch \($0) is kept." } ?? ""
        session.archive(detail: "Idle cleanup removed this agent’s worktree.\(branch)", at: now)
        usageDidChange()
        return true
    }
}
