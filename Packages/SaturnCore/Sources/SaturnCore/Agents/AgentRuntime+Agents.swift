import Foundation

extension AgentRuntime {
    public func createRunAgent(
        in project: Project,
        kind: AgentKind,
        model: String? = nil,
        skills: [String] = [],
        name: String? = nil,
        runId: Int64,
        runStepId: Int64?,
        planTaskId: String? = nil,
        task: String,
        readOnlyWorktree: (path: URL, branch: String?)? = nil,
        permissionMode: PermissionMode? = nil,
        git: GitClient,
        now: Date = .now
    ) async throws -> AgentSession {
        try Self.refuseSSHProject(project)
        guard let projectId = project.id else { throw AgentError.emptyTask }
        let role = configuredRole(kind, in: project)
        let model = model?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.model
        guard ModelCatalog.isValid(model) else { throw AgentError.unknownModel(model) }
        if ModelCatalog.agentProvider(for: model) == .claude {
            guard providerMode != nil else { throw AgentError.providerNotChosen }
        }
        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.name
        guard let agentName = try agentNames(for: base, count: 1, inProject: projectId).first else {
            throw WorktreeError.invalidName(base)
        }
        let baseBranch = try await git.baseBranch(of: project.url)
        var worktreePath: String?
        var branch: String?
        var resolvedBase = baseBranch
        var port: Int?
        if let readOnlyWorktree {
            worktreePath = readOnlyWorktree.path.path
            branch = readOnlyWorktree.branch
            port = try reservedPorts.removeValue(forKey: realPath(of: readOnlyWorktree.path)) ?? nextPort(forProject: projectId)
        } else if role.editsCode {
            let taskSlug = Slug.make(task.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " "))
            let worktree = try await WorktreeManager(project: project, git: git)
                .create(agent: agentName, slug: taskSlug.isEmpty ? "task" : taskSlug, from: baseBranch)
            worktreePath = worktree.path.path
            branch = worktree.branch
            resolvedBase = baseBranch ?? worktree.head
            port = try nextPort(forProject: projectId)
        }
        let agent = try database.insert(Agent(
            projectId: projectId,
            runId: runId,
            role: role.id,
            name: agentName,
            worktreePath: worktreePath,
            branch: branch,
            status: .idle,
            model: model,
            task: task,
            baseBranch: resolvedBase,
            runStepId: runStepId,
            readOnly: !role.editsCode,
            planTaskId: planTaskId,
            port: port,
            skills: skills,
            permissionMode: permissionMode,
            createdAt: now,
            updatedAt: now
        ))
        guard let session = session(for: agent) else { throw AgentError.emptyTask }
        usageDidChange()
        if let readOnlyWorktree {
            adoptIntegrationSetupLog(from: readOnlyWorktree.path, into: session)
        } else if worktreePath != nil {
            try await prepareWorktree(of: session)
        }
        return session
    }

    public func openWorktree(for session: AgentSession, in project: Project, git: GitClient) async throws {
        try Self.refuseSSHProject(project)
        let agent = session.agent
        let baseBranch = try await git.baseBranch(of: project.url)
        let taskSlug = Slug.make((agent.task.nilIfEmpty ?? "chat").split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " "))
        let worktree = try await WorktreeManager(project: project, git: git)
            .create(agent: agent.name, slug: taskSlug.isEmpty ? "chat" : taskSlug, from: baseBranch)
        session.adoptWorktree(worktree, baseBranch: baseBranch, port: try nextPort(forProject: agent.projectId))
        usageDidChange()
        try await prepareWorktree(of: session)
    }

    func chatOwnerKind(in project: Project, taskId: Int64) throws -> AgentKind {
        AgentKind.owner(of: try database.task(id: taskId), global: project.isGlobal)
    }

    func configuredRole(_ kind: AgentKind, in project: Project) -> RoleDefinition {
        ProjectPreferences.load(repository: project.filesRoot).role(for: kind)
    }

    public func createChatOwner(in project: Project, taskId: Int64, model: String? = nil, now: Date = .now) throws -> AgentSession {
        guard let projectId = project.id else { throw AgentError.emptyTask }
        let kind = try chatOwnerKind(in: project, taskId: taskId)
        let role = configuredRole(kind, in: project)
        let resolvedModel = model?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.model
        guard ModelCatalog.isValid(resolvedModel) else { throw AgentError.unknownModel(resolvedModel) }
        if ModelCatalog.agentProvider(for: resolvedModel) == .claude {
            guard providerMode != nil else { throw AgentError.providerNotChosen }
        }
        guard let name = try agentNames(for: role.name, count: 1, inProject: projectId).first else {
            throw WorktreeError.invalidName(role.name)
        }
        let agent = try database.insert(Agent(
            projectId: projectId, role: kind.rawValue, name: name, status: .idle, model: resolvedModel,
            readOnly: !project.isGlobal, taskId: taskId, createdAt: now, updatedAt: now
        ))
        guard let session = session(for: agent) else { throw AgentError.emptyTask }
        usageDidChange()
        return session
    }

    func loadedSession(for agent: Agent) -> AgentSession? {
        guard let id = agent.id else { return nil }
        return loadedSessions.first { $0.id == id }
    }

    func activeLoadedSessionsByID() -> [Int64: AgentSession] {
        Dictionary(
            uniqueKeysWithValues: loadedSessions.lazy
                .filter { $0.isRunning || $0.isQueued }
                .map { ($0.id, $0) }
        )
    }

    public func pauseAll(inProject projectId: Int64) throws -> Int {
        var paused = 0
        let active = loadedSessions
            .filter { $0.agent.projectId == projectId && ($0.isRunning || $0.isQueued) }
            .sorted { ($0.agent.createdAt, $0.id) < ($1.agent.createdAt, $1.id) }
        for session in active {
            session.pause()
            paused += 1
        }
        return paused
    }

    public func reassign(
        _ session: AgentSession, toRun runId: Int64, runStepId: Int64?, planTaskId: String, task: String, skills: [String] = [], in project: Project, git: GitClient
    ) async throws {
        try Self.refuseSSHProject(project)
        let agent = session.agent
        let manager = WorktreeManager(project: project, git: git)
        let base = try await git.baseBranch(of: project.url) ?? "HEAD"
        let slug = Slug.make(task.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")).nilIfEmpty ?? "task"
        var branch = try manager.branchName(agent: agent.name, slug: slug)
        if try await git.hasCommit("refs/heads/\(branch)", in: project.url) { branch += "-run-\(runId)" }
        let worktree: URL
        if let existing = agent.worktreeURL, (try? await project.fileSystem.fileExists(existing)) == true {
            let status = try await git.run(["status", "--porcelain"], in: existing)
            guard status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw RunDriverError.notReady("\(agent.name) has uncommitted changes in its worktree, so it can’t take a new task.")
            }
            try await git.run(["switch", "-c", branch, base], in: existing)
            worktree = existing
        } else {
            let created = try await manager.create(agent: agent.name, slug: slug + (branch.hasSuffix("-run-\(runId)") ? "-run-\(runId)" : ""), from: base)
            worktree = created.path
            branch = created.branch ?? branch
        }
        session.reassign(runId: runId, runStepId: runStepId, planTaskId: planTaskId, task: task, skills: skills, worktree: worktree, branch: branch, baseBranch: base)
        usageDidChange()
        try await prepareWorktree(of: session)
    }

    public func runSessions(runId: Int64, projectId: Int64) throws -> [AgentSession] {
        try database.agents(inProject: projectId).filter { $0.runId == runId }.compactMap { session(for: $0) }
    }
}

