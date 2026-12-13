import SaturnCore
import Foundation

extension RunCriterion: @retroactive Identifiable {
    public var id: String { criterion }
}

extension RunCriterion.Status {
    var mark: String {
        switch self {
        case .pass: "✓"
        case .fail: "✕"
        case .notVerified: "!"
        case .pending: "○"
        }
    }

    var title: String {
        switch self {
        case .pass: "Passed"
        case .fail: "Failed"
        case .notVerified: "Not verified"
        case .pending: "Pending"
        }
    }
}

struct WorkerLine: Hashable, Identifiable {
    let id: Int64
    let name: String
    let model: String
    let command: String?
    let startedAt: Date
    let costUSD: Double
    let state: WorkerState
}

struct FileChange: Hashable, Identifiable {
    let path: String
    let added: Int
    let deleted: Int

    var id: String { path }
}

struct TaskPaneData {
    var criteria: [RunCriterion] = []
    var workers: [WorkerLine] = []
    var hasPlanned = false
    var changes: [FileChange] = []
    var openPins: [Pin] = []
    var checks = ChatChecks.make(run: nil, steps: [], hasWorkers: true)
    var screenshots: [Evidence] = []
}

extension DaemonWorkspace {
    func loadCriteria(_ run: Run) async -> [RunCriterion] {
        guard let id = run.id else { return [] }
        return (try? await send(RunCommands.Criteria(runId: id))) ?? []
    }

    func loadFileChanges(_ run: Run, in project: Project) async -> [FileChange] {
        guard let set = await loadChanges(for: run, in: project) else { return [] }
        return set.paths.map { FileChange(path: $0.path, added: $0.additions, deleted: $0.deletions) }.sorted { $0.path < $1.path }
    }

    func workerLines(_ chat: Chat, in project: Project) -> [WorkerLine] {
        chatWorkers(chat, in: project).map { worker in
            let agent = worker.agent
            return WorkerLine(
                id: agent.id ?? 0, name: displayName(of: agent, in: project),
                model: ModelCatalog.option(for: agent.model)?.title ?? agent.model,
                command: worker.session.flatMap(Self.currentCommand), startedAt: agent.createdAt,
                costUSD: agent.costUSD, state: worker.state
            )
        }
    }

    private static func currentCommand(_ session: LiveAgentSession) -> String? {
        guard case .tool(let tool) = TranscriptLayout.activity(session.transcript.entries, live: session.transcript.liveEntry) else { return nil }
        let target = tool.target(relativeTo: session.agent.worktreePath).trimmingCharacters(in: .whitespacesAndNewlines)
        return target.isEmpty ? tool.name : "\(tool.name) \(target)"
    }

    func taskPaneData(chat: Chat, run: Run?, in project: Project) async -> TaskPaneData {
        var data = TaskPaneData()
        data.workers = workerLines(chat, in: project)
        data.checks = chatChecks(for: chat, run: run)
        data.hasPlanned = run != nil || !data.workers.isEmpty
        guard let run, let id = run.id else { return data }
        async let criteria = loadCriteria(run)
        async let changes = loadFileChanges(run, in: project)
        data.openPins = ((try? database.pins(runId: id)) ?? []).filter { $0.status == .open }
        data.screenshots = ((try? database.evidence(runId: id)) ?? []).filter { $0.kind == .screenshot }
        data.criteria = await criteria
        data.changes = await changes
        return data
    }
}
