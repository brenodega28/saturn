import Foundation

extension SaturnHost {
    func registerMachineCommands() {
        router.register(MachineCommands.Detail.self) { [unowned self] _ in
            await machineDetail()
        }
        router.register(MachineCommands.RunDiagnostics.self) { [unowned self] _ in
            await machine.runDiagnostics(await diagnosticsInput())
        }
        router.register(MachineCommands.Fix.self) { [unowned self] command in
            do {
                return try await machine.fix(command.fixID)
            } catch {
                throw CommandFailure(code: .failed, message: "Couldn’t \(command.fixID.title.lowercased()): \(error.localizedDescription)")
            }
        }
        router.register(MachineCommands.Report.self) { [unowned self] _ in
            MachineReportText(text: MachineReport.text(detail: await machineDetail()))
        }
    }

    public func machineDetail(now: Date = .now) async -> MachineDetail {
        if hostHealth == nil { sampleHostHealth() }
        let probe = machine.probe
        let facts = await probe.facts()
        let projects = localProjects()
        let sizes = await machine.diskSizes(of: projects.map(\.url))
        let running = runningAgents()
        let processes = await probe.processes(running.compactMap(\.processID))
        let tools = await machine.installedTools()
        let topApp = await probe.topMemoryApps(limit: 1).first
        return MachineDetailBuilder.build(MachineDetailBuilder.Parts(
            name: machineName, facts: facts, health: hostHealth ?? HostHealth(sample: HostHealthSample(sampledAt: now)),
            network: healthSampler.network, memoryTopApp: topApp, history: healthSampler.healthHistory.points,
            projects: projects.compactMap { machineProject($0, diskBytes: sizes[$0.url.path] ?? 0) }, agents: running,
            processes: processes, tools: tools, diagnostics: machine.lastDiagnostics, now: now
        ))
    }

    func diagnosticsInput() async -> MachineDiagnostics.Input {
        if hostHealth == nil { sampleHostHealth() }
        let projects = localProjects()
        return MachineDiagnostics.Input(
            claude: claudeState, projectFolders: projects.map(\.url), health: hostHealth,
            memoryBytes: await machine.probe.facts().memoryBytes, dockerProjects: MachineDetailBuilder.dockerProjects(projects)
        )
    }

    func recordHostHealth(_ sample: HostHealthSample, network: MachineNetwork? = nil) {
        if let network { healthSampler.record(network: network) }
        hostHealth = healthSampler.record(sample)
        publishLive()
    }

    var machineName: String {
        environment.hostName.replacing(/\.local$/, with: "")
    }

    var claudeState: MachineDiagnostics.ClaudeState {
        guard environment.claudePath != nil else { return .missing }
        guard runtime.isClaudeAccountReady else {
            return .notSignedIn(problem: environment.providerProblem ?? "Claude Code isn’t signed in on this machine. Run claude once and log in.")
        }
        switch environment.report?.provider {
        case .claudeSignIn(let account, _)?: return .signedIn(account: account)
        case .apiKey?: return .signedIn(account: "API key")
        default: return .signedIn(account: nil)
        }
    }

    func localProjects() -> [Project] {
        ((try? database.openProjects()) ?? []).filter { $0.host == nil }
    }

    func machineProject(_ project: Project, diskBytes: Int64) -> MachineProject? {
        guard let id = project.id else { return nil }
        let openTasks = ((try? database.tasks(projectId: id)) ?? []).filter { $0.isTask && !$0.isClosed }
        let summaries = driver.taskSummaries(for: openTasks)
        let chats = openTasks
            .compactMap { $0.id.flatMap { summaries[$0]?.stage } }
            .filter(MachineDetailBuilder.activeStages.contains)
        let workers = runtime.loadedSessions
            .filter { $0.agent.projectId == id && !$0.agent.ownsChat && $0.isRunning }
            .sorted { ($0.agent.createdAt, $0.id) < ($1.agent.createdAt, $1.id) }
            .map { MachineProject.WorkerRef(role: role(of: $0.agent)) }
        return MachineProject(
            id: id, name: project.name, path: project.path, branch: MachineDetailBuilder.branch(of: project.url),
            chats: chats.map { MachineProject.ChatRef(stage: $0.rawValue) }, workers: workers, diskBytes: diskBytes
        )
    }

    func runningAgents() -> [RunningAgent] {
        let runningByProject = Dictionary(
            grouping: runtime.loadedSessions
                .filter(\.isRunning)
                .sorted { ($0.agent.createdAt, $0.id) < ($1.agent.createdAt, $1.id) },
            by: \.agent.projectId
        )
        guard !runningByProject.isEmpty else { return [] }
        return ((try? database.liveProjects()) ?? []).flatMap { project -> [RunningAgent] in
            guard let id = project.id, let sessions = runningByProject[id] else { return [] }
            return sessions.compactMap { session in
                let agent = session.agent
                guard let agentID = agent.id else { return nil }
                return RunningAgent(
                    id: agentID, name: agent.name, role: role(of: agent), project: project.name, activity: activity(of: agent, in: project),
                    processID: agent.processID, fallbackStart: agent.updatedAt
                )
            }
        }
    }

    func role(of agent: Agent) -> String {
        AgentKind(id: agent.role)?.rawValue ?? agent.role
    }

    func activity(of agent: Agent, in project: Project) -> String {
        let chat = agent.taskId.flatMap { (try? database.task(id: $0)) ?? nil }
        let title = chat?.title ?? agent.step ?? AgentKind(id: agent.role)?.name ?? agent.role
        guard let worktree = agent.worktreePath, worktree != project.path else { return title }
        let place = worktree.hasPrefix(project.path + "/") ? String(worktree.dropFirst(project.path.count + 1)) : (worktree as NSString).lastPathComponent
        return "\(title) · in \(place)"
    }
}
