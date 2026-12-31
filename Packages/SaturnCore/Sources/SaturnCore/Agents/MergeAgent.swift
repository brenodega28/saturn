import Foundation

extension Agent {
    public var isHidden: Bool { kind?.isHidden == true }
}

extension AgentRuntime {
    public func mergeAgent(inProject projectId: Int64) throws -> AgentSession? {
        try database.agents(inProject: projectId)
            .last { $0.kind == .merger && $0.archivedAt == nil }
            .flatMap { session(for: $0) }
    }

    func createMergeAgent(in project: Project, model: String, now: Date = .now) throws -> AgentSession {
        try Self.refuseSSHProject(project)
        guard let projectId = project.id else { throw AgentError.emptyTask }
        guard ModelCatalog.isValid(model) else { throw AgentError.unknownModel(model) }
        if ModelCatalog.agentProvider(for: model) == .claude, providerMode == nil { throw AgentError.providerNotChosen }
        let name = try agentNames(for: AgentKind.merger.name, count: 1, inProject: projectId).first ?? AgentKind.merger.name
        let agent = try database.insert(Agent(
            projectId: projectId, role: AgentKind.merger.rawValue, name: name, status: .idle, model: model, readOnly: true,
            createdAt: now, updatedAt: now
        ))
        guard let session = session(for: agent) else { throw AgentError.emptyTask }
        usageDidChange()
        return session
    }
}

@MainActor
public final class MergeAgents {
    public typealias Stopped = @MainActor (_ projectId: Int64, _ taskId: Int64, _ reason: String) -> Void

    struct Job: Equatable {
        var taskId: Int64
        var prompt: String
    }

    static let retryLimit = 2

    private let runtime: AgentRuntime
    private var spentRetries: [Int64: Int] = [:]
    var prepare: @MainActor () async throws -> Void = {}
    var deliver: @MainActor (AgentSession, String) -> Void = { session, prompt in session.send(prompt) }
    var onStopped: Stopped?
    private var jobs: [Int64: [Job]] = [:]
    private var nudged: Set<Int64> = []
    private var starting: Set<Int64> = []
    public private(set) var awaitingUser: Set<Int64> = []
    public private(set) var current: [Int64: Int64] = [:]
    public private(set) var lastTask: [Int64: Int64] = [:]

    init(runtime: AgentRuntime) {
        self.runtime = runtime
        runtime.observeTurnEnds { [weak self] session in self?.turnEnded(session) }
    }

    public func waiting(projectId: Int64) -> [Int64] {
        (jobs[projectId] ?? []).map(\.taskId)
    }

    func assign(taskId: Int64, projectId: Int64, prompt: String) {
        var queue = jobs[projectId] ?? []
        if let index = queue.firstIndex(where: { $0.taskId == taskId }) {
            queue[index].prompt = prompt
        } else {
            queue.append(Job(taskId: taskId, prompt: prompt))
        }
        jobs[projectId] = queue
        pump(projectId: projectId)
    }

    func isWorking(projectId: Int64) -> Bool {
        guard current[projectId] != nil else { return false }
        return starting.contains(projectId) || (try? runtime.mergeAgent(inProject: projectId)) != nil
    }

    func reassign(taskId: Int64, projectId: Int64, prompt: String) {
        if !isWorking(projectId: projectId), let stale = current.removeValue(forKey: projectId) {
            awaitingUser.remove(projectId)
            nudged.remove(stale)
        }
        assign(taskId: taskId, projectId: projectId, prompt: prompt)
    }

    func finish(projectId: Int64) {
        awaitingUser.remove(projectId)
        if let taskId = current.removeValue(forKey: projectId) { nudged.remove(taskId) }
        pump(projectId: projectId)
    }

    func awaitUser(projectId: Int64) {
        guard let taskId = current[projectId] else { return }
        awaitingUser.insert(projectId)
        nudged.remove(taskId)
    }

    func grantRetry(taskId: Int64) -> Int? {
        let next = spentRetries[taskId, default: 0] + 1
        guard next <= Self.retryLimit else { return nil }
        spentRetries[taskId] = next
        return next
    }

    private func resetRetries(taskId: Int64) {
        spentRetries[taskId] = nil
    }

    func landed(taskId: Int64, projectId: Int64) {
        resetRetries(taskId: taskId)
        guard current[projectId] == taskId, awaitingUser.contains(projectId) else { return }
        finish(projectId: projectId)
    }

    func cancel(taskId: Int64, projectId: Int64, runId: Int64, stopSession: Bool) {
        resetRetries(taskId: taskId)
        jobs[projectId]?.removeAll { $0.taskId == taskId }
        if jobs[projectId]?.isEmpty == true { jobs[projectId] = nil }
        if lastTask[projectId] == taskId { lastTask[projectId] = nil }
        guard current[projectId] == taskId else { return }
        current[projectId] = nil
        awaitingUser.remove(projectId)
        nudged.remove(taskId)
        if stopSession, let session = try? runtime.mergeAgent(inProject: projectId) {
            if session.isRunning || session.isQueued { session.stop() }
            if session.agent.worktreeURL?.lastPathComponent == "delivery-run-\(runId)" { session.releaseWorktree() }
        }
        pump(projectId: projectId)
    }

    func working(on taskId: Int64, projectId: Int64) {
        lastTask[projectId] = taskId
    }

    func send(_ text: String, projectId: Int64) throws -> Bool {
        guard let session = try runtime.mergeAgent(inProject: projectId) else { return false }
        if awaitingUser.remove(projectId) != nil, let taskId = current[projectId] { nudged.remove(taskId) }
        deliver(session, text)
        return true
    }

    private func pump(projectId: Int64) {
        guard current[projectId] == nil, var queue = jobs[projectId], !queue.isEmpty else { return }
        let job = queue.removeFirst()
        jobs[projectId] = queue.isEmpty ? nil : queue
        current[projectId] = job.taskId
        lastTask[projectId] = job.taskId
        starting.insert(projectId)
        Task { [weak self] in
            guard let self else { return }
            defer { starting.remove(projectId) }
            do {
                try await prepare()
                deliver(try ensureAgent(projectId: projectId), job.prompt)
            } catch {
                onStopped?(projectId, job.taskId, "Saturn couldn’t start the merge agent: \(error.localizedDescription)")
                finish(projectId: projectId)
            }
        }
    }

    private func ensureAgent(projectId: Int64) throws -> AgentSession {
        if let existing = try runtime.mergeAgent(inProject: projectId) { return existing }
        guard let project = try runtime.database.project(id: projectId) else { throw MergeQueueError.invalid("The project is gone.") }
        let commander = try runtime.database.mainChat(projectId: projectId)
        let model = ModelCatalog.midModel(for: ModelCatalog.agentProvider(for: commander?.chatModel ?? AgentModel.opus.rawValue))
        return try runtime.createMergeAgent(in: project, model: model)
    }

    private func turnEnded(_ session: AgentSession) {
        let agent = session.agent
        guard agent.kind == .merger, let taskId = current[agent.projectId], !starting.contains(agent.projectId), !awaitingUser.contains(agent.projectId), !session.isRunning, !session.isQueued else { return }
        if agent.status != .idle {
            onStopped?(agent.projectId, taskId, "The merge agent stopped: \(agent.lastError ?? agent.status.rawValue).")
            finish(projectId: agent.projectId)
        } else if nudged.insert(taskId).inserted {
            deliver(session, Self.nudge(taskId: taskId))
        } else {
            onStopped?(agent.projectId, taskId, Self.gaveUp(taskId: taskId))
            finish(projectId: agent.projectId)
        }
    }

    static func gaveUp(taskId: Int64) -> String {
        "The merge agent ended its turn twice without reporting on task \(taskId)."
    }

    static func nudge(taskId: Int64) -> String {
        "Saturn (not the user): you ended your turn without calling `\(HandoffTool.reportToCommander.qualifiedName)` for task \(taskId). Finish the conflict and requeue it, then report; or report that you’re blocked and why."
    }
}
