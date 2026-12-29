import Foundation
import GRDB

public struct ExplorerItemWork: Codable, Sendable, Hashable {
    public enum Change: String, Codable, Sendable, Hashable {
        case new, changed
    }

    public var taskId: Int64
    public var title: String
    public var status: ChatStatus
    public var stage: String
    public var change: Change
    public var at: Date

    public init(taskId: Int64, title: String, status: ChatStatus, stage: String, change: Change, at: Date) {
        self.taskId = taskId
        self.title = title
        self.status = status
        self.stage = stage
        self.change = change
        self.at = at
    }
}

struct ExplorerTaskChanges: Sendable, Hashable {
    var taskId: Int64
    var title: String
    var status: ChatStatus
    var stage: String
    var at: Date
    var files: [String: ExplorerItemWork.Change]

    static func merge(_ lhs: ExplorerItemWork.Change, _ rhs: ExplorerItemWork.Change) -> ExplorerItemWork.Change {
        lhs == .new || rhs == .new ? .new : .changed
    }
}

enum ExplorerWork {
    static let window: TimeInterval = 14 * 24 * 60 * 60

    static func work(for item: ExplorerItem, in tasks: [ExplorerTaskChanges]) -> [ExplorerItemWork] {
        tasks.compactMap { task -> ExplorerItemWork? in
            let changes = item.files.compactMap { task.files[$0] }
            guard let first = changes.first else { return nil }
            let change = changes.dropFirst().reduce(first, ExplorerTaskChanges.merge)
            return ExplorerItemWork(taskId: task.taskId, title: task.title, status: task.status, stage: task.stage, change: change, at: task.at)
        }
        .sorted { ($0.at, $0.taskId) > ($1.at, $1.taskId) }
    }

    static func change(for file: ChangedFile.Change) -> ExplorerItemWork.Change {
        switch file {
        case .added, .untracked: .new
        case .modified, .deleted, .renamed: .changed
        }
    }

    static func changes(_ files: [ChangedFile]) -> [String: ExplorerItemWork.Change] {
        files.reduce(into: [:]) { result, file in
            let change = change(for: file.change)
            result[file.path] = result[file.path].map { ExplorerTaskChanges.merge($0, change) } ?? change
        }
    }
}

struct ExplorerTaskCandidate: Sendable {
    var task: Chat
    var stage: String
    var runs: [Run]
    var agents: [Agent]
}

struct ExplorerWorkCollector: Sendable {
    var git: GitClient
    var repository: URL
    var base: String
    var now: Date

    var cutoff: Date { now.addingTimeInterval(-ExplorerWork.window) }

    static func candidates(database: AppDatabase, projectId: Int64, now: Date, stage: (Chat) -> String) throws -> [ExplorerTaskCandidate] {
        let cutoff = now.addingTimeInterval(-ExplorerWork.window)
        let (tasks, runs, agents) = try database.writer.read { db in
            (
                try Chat.filter(Column("projectId") == projectId).fetchAll(db).filter(\.isTask),
                try Run.filter(Column("projectId") == projectId).fetchAll(db),
                try Agent.filter(Column("projectId") == projectId).fetchAll(db)
            )
        }
        let runsByTask = Dictionary(grouping: runs, by: \.taskId)
        return tasks.compactMap { task in
            guard let id = task.id else { return nil }
            let taskRuns = runsByTask[id] ?? []
            let recentlyMerged = taskRuns.contains { ($0.mergedAt ?? .distantPast) >= cutoff }
            guard !task.isClosed || recentlyMerged else { return nil }
            let runIds = Set(taskRuns.compactMap(\.id))
            let taskAgents = agents.filter { agent in
                agent.taskId == id || agent.runId.map(runIds.contains) == true
            }
            return ExplorerTaskCandidate(task: task, stage: stage(task), runs: taskRuns, agents: taskAgents)
        }
    }

    func changes(for candidates: [ExplorerTaskCandidate]) async -> [ExplorerTaskChanges] {
        guard !candidates.isEmpty else { return [] }
        let landed = await landedCommits()
        var result: [ExplorerTaskChanges] = []
        for candidate in candidates {
            guard let id = candidate.task.id else { continue }
            var files: [String: ExplorerItemWork.Change] = [:]
            func absorb(_ more: [String: ExplorerItemWork.Change]) {
                files.merge(more, uniquingKeysWith: ExplorerTaskChanges.merge)
            }
            let merged = candidate.runs.filter { ($0.mergedAt ?? .distantPast) >= cutoff }
            for run in merged {
                if let commit = Self.landedCommit(for: run, in: landed) {
                    absorb(await mergedChanges(commit))
                }
            }
            if !candidate.task.isClosed {
                absorb(await openChanges(candidate))
            }
            guard !files.isEmpty else { continue }
            let at = merged.compactMap(\.mergedAt).max() ?? candidate.task.updatedAt
            result.append(ExplorerTaskChanges(
                taskId: id, title: candidate.task.title, status: candidate.task.status, stage: candidate.stage, at: at, files: files
            ))
        }
        return result
    }

    struct Landed: Sendable, Hashable {
        var hash: String
        var subject: String
    }

    func landedCommits() async -> [Landed] {
        let since = ISO8601DateFormatter().string(from: cutoff.addingTimeInterval(-24 * 60 * 60))
        guard let output = try? await git.run(
            ["log", "--first-parent", "--format=%H%x09%s", "--since=\(since)", "refs/heads/\(base)"], in: repository
        ) else { return [] }
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard let hash = parts.first, !hash.isEmpty else { return nil }
            return Landed(hash: hash, subject: parts.count > 1 ? parts[1] : "")
        }
    }

    static func landedCommit(for run: Run, in landed: [Landed]) -> String? {
        guard let branch = run.deliveryBranch, !branch.isEmpty else { return nil }
        let subjects = [run.title, "Merge \(branch)"].filter { !$0.isEmpty }
        return landed.first { commit in
            commit.subject.contains("'\(branch)'") || subjects.contains(commit.subject)
        }?.hash
    }

    private func mergedChanges(_ commit: String) async -> [String: ExplorerItemWork.Change] {
        guard let output = try? await git.run(["diff", "--name-status", "--no-renames", "\(commit)^1", commit], in: repository) else { return [:] }
        return ExplorerWork.changes(GitClient.parseNameStatus(output))
    }

    private func openChanges(_ candidate: ExplorerTaskCandidate) async -> [String: ExplorerItemWork.Change] {
        var files: [String: ExplorerItemWork.Change] = [:]
        var seenBranches = Set<String>()
        for agent in candidate.agents where agent.archivedAt == nil && !agent.readOnly {
            let agentBase = agent.baseBranch ?? base
            if let path = agent.worktreePath, FileManager.default.fileExists(atPath: path),
               let status = try? await git.status(of: URL(fileURLWithPath: path), base: agentBase) {
                files.merge(ExplorerWork.changes(status.changedFiles), uniquingKeysWith: ExplorerTaskChanges.merge)
                if let branch = agent.branch { seenBranches.insert(branch) }
            } else if let branch = agent.branch, seenBranches.insert(branch).inserted {
                files.merge(await branchChanges(branch, base: agentBase), uniquingKeysWith: ExplorerTaskChanges.merge)
            }
        }
        for run in candidate.runs where run.mergedAt == nil {
            guard let branch = run.deliveryBranch, seenBranches.insert(branch).inserted else { continue }
            files.merge(await branchChanges(branch, base: run.baseBranch ?? base), uniquingKeysWith: ExplorerTaskChanges.merge)
        }
        return files
    }

    private func branchChanges(_ branch: String, base: String) async -> [String: ExplorerItemWork.Change] {
        guard (try? await git.hasCommit("refs/heads/\(branch)", in: repository)) == true,
              let output = try? await git.run(["diff", "--name-status", "--no-renames", "\(base)...refs/heads/\(branch)"], in: repository)
        else { return [:] }
        return ExplorerWork.changes(GitClient.parseNameStatus(output))
    }
}
