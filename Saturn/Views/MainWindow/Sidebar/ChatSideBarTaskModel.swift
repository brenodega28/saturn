import SaturnCore
import Foundation

struct RunCriteriaCommand: DaemonCommand {
    static let name = "run.criteria"
    typealias Response = [CriterionLine]

    var runId: Int64

    private enum CodingKeys: String, CodingKey { case runId, runID }

    init(runId: Int64) { self.runId = runId }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runId = try container.decodeIfPresent(Int64.self, forKey: .runId) ?? container.decode(Int64.self, forKey: .runID)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(runId, forKey: .runId)
        try container.encode(runId, forKey: .runID)
    }
}

struct CriterionLine: Codable, Hashable, Identifiable {
    enum Status: String, Codable, Hashable {
        case pass, fail, notVerified, pending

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

    var criterion: String
    var status: Status
    var evidence: String?

    var id: String { criterion }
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
    var criteria: [CriterionLine] = []
    var workers: [WorkerLine] = []
    var hasPlanned = false
    var changes: [FileChange] = []
    var openPins: [Pin] = []
    var checks = ChatChecks.make(run: nil, steps: [], hasWorkers: true)
    var screenshots: [Evidence] = []
}

extension DaemonWorkspace {
    func loadCriteria(_ run: Run) async -> [CriterionLine] {
        guard let id = run.id else { return [] }
        return (try? await send(RunCriteriaCommand(runId: id))) ?? []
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
