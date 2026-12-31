import Foundation

extension SaturnHost {
    func registerCommands() {
        ensureMainChats()
        registerProjectCommands()
        registerChatCommands()
        registerRunCommands()
        registerAgentCommands()
        registerApprovalCommands()
        registerSettingsCommands()
        registerCodeCommands()
        registerRemoteAccessCommands()
        registerFleetCommands()
        registerProjectMachineCommands()
        registerUsageCommands()
        registerMachineCommands()
        registerAgentCLICommands()
        registerMergeQueueCommands()
        registerOriginCommands()
        registerEvalSuiteCommands()
        registerEvalMetricsCommands()
        registerExplorerCommands()
    }

    private func registerMergeQueueCommands() {
        router.register(MergeQueueCommands.Remove.self) { [unowned self] command in
            try await mergeQueue.remove(taskId: command.taskId)
            return Done()
        }
        router.register(MergeQueueCommands.Reorder.self) { [unowned self] command in
            let fixed = Set(try mergeQueue.items(projectId: command.projectId).filter { !$0.state.holdsPlace || $0.state == .merging }.map(\.taskId))
            try mergeQueue.reorder(projectId: command.projectId, taskIds: command.taskIds.filter { !fixed.contains($0) })
            return Done()
        }
    }

    private func registerUsageCommands() {
        router.register(UsageCommands.RefreshLimits.self) { [unowned self] _ in
            await planLimits.refresh()
        }
    }

    func ensureMainChats() {
        for project in (try? database.openProjects()) ?? [] {
            guard let id = project.id else { continue }
            FailureLog.attempt("create the main chat for \(project.name)") { try database.ensureMainChat(projectId: id) }
        }
    }

    public func perform<C: DaemonCommand>(_ command: C) async throws -> C.Response {
        let result = await router.handle(try CommandCoding.envelope(command))
        return try CommandCoding.response(of: C.self, from: result)
    }

    func handle(_ envelope: CommandEnvelope, origin: ClientOrigin = .local) async -> ResultEnvelope {
        await router.handle(envelope, origin: origin)
    }

    func requireProject(_ id: Int64) throws -> Project {
        guard let project = try database.project(id: id) else { throw CommandFailure.notFound("The project") }
        return project
    }

    func requireChat(_ id: Int64) throws -> Chat {
        guard let chat = try database.task(id: id) else { throw CommandFailure.notFound("The chat") }
        return chat
    }

    func requireRun(_ id: Int64) throws -> Run {
        guard let run = try database.run(id: id) else { throw CommandFailure.notFound("The run") }
        return engine.runs[id] ?? run
    }

    func requireSession(_ id: Int64) throws -> AgentSession {
        guard let agent = try database.agent(id: id), let session = runtime.session(for: agent) else { throw CommandFailure.notFound("The agent") }
        return session
    }

    func requireGit(for project: Project) throws -> GitClient {
        guard let git = git(for: project) else {
            throw CommandFailure(code: .failed, message: "Saturn couldn’t find git on \(identity.name). Install the Xcode Command Line Tools there and check again.")
        }
        return git
    }

    func runSetup(for project: Project) async throws -> ProjectScan {
        guard let id = project.id else { throw CommandFailure.notFound("The project") }
        let (scan, settings) = try await ProjectSetup.run(for: project, git: git(for: project))
        try database.updateSettings(settings, forProject: id)
        runtime.startQueuedTurns(inProject: id)
        return scan
    }

    func worktreeManager(for project: Project) async throws -> WorktreeManager {
        if let destination = project.host {
            let client = SSHClient(destination: destination, runner: runner)
            return await WorktreeManager.make(repository: project.url, git: GitClient(ssh: client), fileSystem: SSHFileSystem(client: client))
        }
        return WorktreeManager(repository: project.url, git: try requireGit(for: project))
    }

    private func registerProjectCommands() {
        router.register(ProjectCommands.Open.self) { [unowned self] command in
            guard let git else { throw CommandFailure(code: .failed, message: "Saturn couldn’t find git on \(identity.name). Install the Xcode Command Line Tools there and check again.") }
            let root: URL
            do {
                root = try await git.repositoryRoot(containing: URL(fileURLWithPath: command.path, isDirectory: true))
            } catch is CommandError {
                throw CommandFailure(code: .failed, message: "\(command.path) isn’t inside a git repository. Saturn needs git to give each agent its own worktree.")
            }
            var project = try database.openProject(at: root)
            if let id = project.id { try database.ensureMainChat(projectId: id) }
            project = await recordRootCommit(of: project)
            _ = try? await refresh(project)
            return project
        }
        router.register(ProjectCommands.OpenRemote.self) { [unowned self] command in
            let host = RemoteHost(client: SSHClient(destination: command.host, runner: runner))
            let root = try await host.repositoryRoot(containing: command.path)
            var project = try database.openRemoteProject(path: root, host: command.host)
            checkHostCapabilities(of: project)
            if let id = project.id { try database.ensureMainChat(projectId: id) }
            project = await recordRootCommit(of: project)
            return project
        }
        router.register(ProjectCommands.Clone.self) { [unowned self] command in
            let destination = URL(fileURLWithPath: command.destination, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw CommandFailure(code: .failed, message: "\(destination.path) already exists. Choose another folder name.")
            }
            guard let git else { throw CommandFailure(code: .failed, message: "Saturn couldn’t find git on \(identity.name).") }
            try await git.clone(command.remote, to: destination)
            return try await perform(ProjectCommands.Open(path: destination.path))
        }
        router.register(ProjectCommands.Close.self) { [unowned self] command in
            try database.closeProject(id: command.projectID)
            apps.forgetInactive(projectId: command.projectID)
            return Done()
        }
        router.register(ProjectCommands.Forget.self) { [unowned self] command in
            try database.forgetProject(id: command.projectID)
            apps.forgetInactive(projectId: command.projectID)
            return Done()
        }
        router.register(ProjectCommands.Rename.self) { [unowned self] command in
            try database.renameProject(id: command.projectID, to: command.name)
            return Done()
        }
        router.register(ProjectCommands.UpdateSettings.self) { [unowned self] command in
            try database.updateSettings(command.settings, forProject: command.projectID)
            runtime.startQueuedTurns(inProject: command.projectID)
            return Done()
        }
        router.register(ProjectCommands.Refresh.self) { [unowned self] command in
            try await refresh(try requireProject(command.projectID))
        }
        router.register(ProjectCommands.ConfigFiles.self) { [unowned self] command in
            ProjectConfigFiles.collect(in: try requireProject(command.projectID).url)
        }
        router.register(ProjectCommands.RecheckHostCapabilities.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            do {
                return HostCapabilitiesResult(capabilities: try await chatSession.capabilities.recheck(project))
            } catch {
                throw CommandFailure(code: .failed, message: "Couldn’t check \(project.name)’s host: \(error.localizedDescription)")
            }
        }
        router.register(ProjectCommands.CheckHarness.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            return try await runtime.checkHarness(of: project, git: try requireGit(for: project))
        }
        router.register(ProjectCommands.UpdateAgentNames.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            return try LegacyAgentNames.rewrite(in: project.filesRoot)
        }
        router.register(ProjectCommands.CreateWorktree.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            try await worktreeManager(for: project).create(agent: command.agent, slug: command.slug)
            return Done()
        }
        router.register(ProjectCommands.RemoveWorktree.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let manager = try await worktreeManager(for: project)
            guard let worktree = try await manager.list().first(where: { $0.path.path == command.path || realPath(of: $0.path) == realPath(of: URL(fileURLWithPath: command.path)) }) else {
                throw CommandFailure.notFound("The worktree")
            }
            server?.broadcast(.event(.worktreeRemoving(path: worktree.path.path)))
            try await manager.remove(worktree, force: command.force, deleteBranch: command.deleteBranch)
            return Done()
        }
        router.register(ProjectCommands.DeleteOrphanedDirectory.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            try await worktreeManager(for: project).deleteOrphanedDirectory(URL(fileURLWithPath: command.path, isDirectory: true))
            return Done()
        }
    }

    func refresh(_ project: Project) async throws -> ProjectStatus {
        if project.host == nil, !FileManager.default.fileExists(atPath: project.path) {
            return ProjectStatus(missing: true)
        }
        let manager = try await worktreeManager(for: project)
        let recovery = try await manager.recover()
        let branch: String?
        if project.host == nil, let fastBranch = Self.fastCurrentBranch(in: project.url) {
            branch = fastBranch.name
        } else {
            branch = try await requireGit(for: project).currentBranch(in: project.url)
        }
        if project.host == nil {
            refreshPluginSkillsIfNeeded(for: project)
            let config = ProjectConfigLoader.load(repository: project.filesRoot)
            reportMigration(RoleMigration.takeNotices(for: project.filesRoot), in: project)
            FailureLog.attempt("post the check setup notice for \(project.name)") { try CheckSetupNotice.postIfNeeded(for: project, config: config, database: database) }
        }
        checkHostCapabilities(of: project)
        return ProjectStatus(
            branch: branch, worktrees: recovery.worktrees.map(WorktreeInfo.init), pruned: recovery.pruned.map(WorktreeInfo.init),
            orphanedDirectories: recovery.orphanedDirectories.map(\.path), hostCapabilities: chatSession.capabilities.latest(for: project)
        )
    }

    private struct FastBranchResult {
        let name: String?
    }

    private static func fastCurrentBranch(in repository: URL) -> FastBranchResult? {
        let headFile = repository.appending(path: ".git/HEAD")
        guard let text = try? String(contentsOf: headFile, encoding: .utf8) else { return nil }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ref: refs/heads/") {
            let name = String(line.dropFirst("ref: refs/heads/".count))
            guard !name.isEmpty, !name.hasPrefix(".") else { return nil }
            return FastBranchResult(name: name)
        }
        if (line.count == 40 || line.count == 64), line.allSatisfy(\.isHexDigit) {
            return FastBranchResult(name: nil)
        }
        return nil
    }

    private func refreshPluginSkillsIfNeeded(for project: Project) {
        guard let id = project.id else { return }
        let signature = PluginSkillRefreshTracker.enabledPluginsSignature(in: project.url)
        guard let signature else {
            pluginSkillCache[id] = []
            PluginSkillRefreshTracker.shared.clear(daemonID: identity.id, projectID: id)
            return
        }
        guard let claude = runtime.claudeExecutable else { return }
        let now = ContinuousClock.now
        guard PluginSkillRefreshTracker.shared.beginRefreshIfStale(daemonID: identity.id, projectID: id, signature: signature, now: now) else {
            return
        }
        let projectURL = project.url
        let commandRunner = runner
        let daemonID = identity.id
        Task { [weak self] in
            let plugins = try? await SkillPluginInstaller(claude: claude, runner: commandRunner).projectPlugins(in: projectURL)
            await MainActor.run {
                if let plugins {
                    self?.pluginSkillCache[id] = Set(plugins.flatMap(\.skills))
                    PluginSkillRefreshTracker.shared.finishRefresh(
                        daemonID: daemonID, projectID: id, signature: signature, succeeded: true, now: .now
                    )
                } else {
                    PluginSkillRefreshTracker.shared.finishRefresh(
                        daemonID: daemonID, projectID: id, signature: signature, succeeded: false, now: .now
                    )
                }
            }
        }
    }

    private func checkHostCapabilities(of project: Project) {
        Task { [chatSession] in _ = try? await chatSession.capabilities.current(for: project) }
    }

    private func reportMigration(_ notices: [MigrationNotice], in project: Project) {
        guard let id = project.id, !notices.isEmpty else { return }
        let body = "Roles are now built-in Commander, Pilot, Builder and Checker agents. Saturn updated this project:\n\n"
            + notices.map { "- \($0.file): \($0.message)" }.joined(separator: "\n")
        FailureLog.attempt("post the role migration notice for \(project.name)") { try database.createChatRequest(ChatRequest(
            projectId: id, kind: .notice, title: "\(project.name) moved from roles to agent kinds", body: body, createdAt: .now
        )) }
    }

    private func registerRunCommands() {
        router.register(RunCommands.Start.self) { [unowned self] command in
            let chat = try requireChat(command.chatID)
            return try await chatSession.startRun(on: chat, title: command.title, brief: command.brief, in: try requireProject(chat.projectId))
        }
        router.register(RunCommands.ResolveApproval.self) { [unowned self] command in
            let run = try requireRun(command.runID)
            if RunEngine.isFailedFinish(engine.holds[command.runID] ?? (try? database.engineState(runId: command.runID))?.hold) {
                try engine.resolveFailedFinish(run, approved: command.approved, note: command.note)
                return Done()
            }
            try engine.resolveApproval(try heldRun(command.runID, requestID: command.requestID, reasons: [.approval]), approved: command.approved, note: command.note)
            return Done()
        }
        router.register(RunCommands.ResolveGates.self) { [unowned self] command in
            try engine.resolveGates(try heldRun(command.runID, requestID: command.requestID, reasons: [.gates]), proceed: command.proceed, note: command.note)
            return Done()
        }
        router.register(RunCommands.ResolveLoopLimit.self) { [unowned self] command in
            try engine.resolveLoopLimit(try heldRun(command.runID, requestID: command.requestID, reasons: [.loopLimit]), continueOnce: command.continueOnce)
            return Done()
        }
        router.register(RunCommands.ResolveFailure.self) { [unowned self] command in
            try engine.resolveFailure(try heldRun(command.runID, requestID: command.requestID, reasons: [.stepFailed, .timedOut]), retry: command.retry)
            return Done()
        }
        router.register(RunCommands.ResolveHold.self) { [unowned self] command in
            guard let action = HoldAction(rawValue: command.action) else {
                throw CommandFailure(code: .invalidArguments, message: "Unknown hold action “\(command.action)”. Use continue, fail or retry.")
            }
            let run = try heldRun(command.runID, requestID: command.requestID, reasons: Set(HoldReason.allCases).subtracting([.approval]))
            try engine.resolveHold(run, action: action)
            return Done()
        }
        router.register(RunCommands.RetryStep.self) { [unowned self] command in
            try engine.retryStep(try requireRun(command.runID))
            return Done()
        }
        router.register(RunCommands.Pause.self) { [unowned self] command in
            try await engine.pause(try requireRun(command.runID))
            return Done()
        }
        router.register(RunCommands.Resume.self) { [unowned self] command in
            try engine.resume(try requireRun(command.runID))
            return Done()
        }
        router.register(RunCommands.Cancel.self) { [unowned self] command in
            try await engine.cancel(try requireRun(command.runID))
            return Done()
        }
        router.register(RunCommands.Merge.self) { [unowned self] command in
            try await engine.mergeDelivery(try requireRun(command.runID), method: command.method)
            return Done()
        }
        router.register(RunCommands.Push.self) { [unowned self] command in
            try await engine.push(try requireRun(command.runID))
        }
        router.register(RunCommands.DiffSummary.self) { [unowned self] command in
            await driver.diffInfo(try requireRun(command.runID))
        }
        router.register(RunCommands.AskToCombine.self) { [unowned self] command in
            try await driver.askToCombine(command.conflict, in: try requireRun(command.runID))
        }
        router.register(RunCommands.KeepBranch.self) { [unowned self] command in
            try await driver.keep(command.winner, resolving: command.conflict, in: try requireRun(command.runID))
            return Done()
        }
        router.register(RunCommands.StageForMergeTool.self) { [unowned self] command in
            let staged = try await driver.stageForMergeTool(command.conflict, in: try requireRun(command.runID))
            return StagedMerge(worktree: staged.worktree.path, files: staged.files)
        }
    }

    private func registerAgentCommands() {
        router.register(AgentCommands.Spawn.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let sessions = try await runtime.spawn(
                in: project, kind: command.kind, count: command.count, git: try requireGit(for: project), pinned: command.pinned,
                name: command.name, model: command.model, task: command.task, skills: command.skills
            )
            return sessions.map(\.id)
        }
        router.register(AgentCommands.Send.self) { [unowned self] command in
            try requireSession(command.agentID).send(command.text, images: command.attachments)
            return Done()
        }
        router.register(AgentCommands.Perform.self) { [unowned self] command in
            let session = try requireSession(command.agentID)
            switch command.action {
            case .pause: session.pause()
            case .resume: session.resume()
            case .stop: session.stop()
            case .restart: session.restart()
            case .takeOver: session.takeOver()
            case .handBack: session.handBack()
            case .retrySetup: runtime.retrySetup(session)
            case .togglePin: session.togglePin()
            }
            return Done()
        }
        router.register(AgentCommands.SetPinned.self) { [unowned self] command in
            try requireSession(command.agentID).setPinned(command.pinned)
            return Done()
        }
        router.register(AgentCommands.SetModel.self) { [unowned self] command in
            guard ModelCatalog.isValid(command.model) else { throw AgentError.unknownModel(command.model) }
            try requireSession(command.agentID).setModel(command.model)
            return Done()
        }
        router.register(AgentCommands.Delete.self) { [unowned self] command in
            let session = try requireSession(command.agentID)
            let project = try requireProject(session.agent.projectId)
            try await runtime.delete(session, in: project, git: try requireGit(for: project), deleteBranch: command.deleteBranch)
            return Done()
        }
        router.register(AgentCommands.PauseAll.self) { [unowned self] command in
            try runtime.pauseAll(inProject: command.projectID)
        }
        router.register(AgentCommands.StartQueued.self) { [unowned self] command in
            runtime.startQueuedTurns(inProject: command.projectID)
            return Done()
        }
        router.register(AgentCommands.ReadMemory.self) { [unowned self] command in
            guard let agent = try database.agent(id: command.agentID) else { throw CommandFailure.notFound("The agent") }
            return runtime.memory(for: agent)?.read()
        }
        router.register(AgentCommands.WriteMemory.self) { [unowned self] command in
            guard let agent = try database.agent(id: command.agentID), let memory = runtime.memory(for: agent) else {
                throw CommandFailure.notFound("The agent’s memory")
            }
            if let text = command.text { try memory.write(text) } else { try memory.clear() }
            return Done()
        }
    }

    private func registerApprovalCommands() {
        router.register(ApprovalCommands.AnswerQuestion.self) { [unowned self] command in
            let answer = command.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { throw CommandFailure(code: .invalidArguments, message: "Type an answer first.") }
            guard let request = try database.chatRequest(id: command.requestID) else { throw CommandFailure.notFound("The question") }
            guard request.status == .open else { throw CommandFailure.alreadyAnswered("This question") }
            try database.resolveChatRequest(id: command.requestID, response: answer)
            if let agentID = request.agentId, let agent = try database.agent(id: agentID) {
                runtime.session(for: agent)?.send(answer)
            }
            return Done()
        }
        router.register(ApprovalCommands.AnswerPermission.self) { [unowned self] command in
            let request: PermissionRequest?
            if let id = command.permissionRequestID {
                request = try database.permissionRequest(id: id)
            } else if let id = command.chatRequestID {
                request = try database.permissionRequest(requestId: id)
            } else {
                request = nil
            }
            guard let request, let id = request.id else { throw CommandFailure.notFound("The permission request") }
            guard request.status == .pending else { throw CommandFailure.alreadyAnswered("This permission request") }
            try runtime.answerPermission(requestId: id, decision: command.decision)
            return Done()
        }
        router.register(ApprovalCommands.Dismiss.self) { [unowned self] command in
            guard let request = try database.chatRequest(id: command.requestID) else { throw CommandFailure.notFound("The request") }
            guard request.status == .open else { throw CommandFailure.alreadyAnswered("This request") }
            try database.resolveChatRequest(id: command.requestID, status: .dismissed)
            return Done()
        }
        router.register(ApprovalCommands.Resolve.self) { [unowned self] command in
            guard let request = try database.chatRequest(id: command.requestID) else { throw CommandFailure.notFound("The request") }
            guard request.status == .open else { throw CommandFailure.alreadyAnswered("This request") }
            try database.resolveChatRequest(id: command.requestID, response: command.response)
            return Done()
        }
    }

    private func registerSettingsCommands() {
        router.register(SettingsCommands.SetProviderMode.self) { [unowned self] command in
            try updateSettings { $0.providerMode = command.mode }
            return await checkEnvironment()
        }
        router.register(SettingsCommands.SetAutoFailover.self) { [unowned self] command in
            try updateSettings { $0.autoFailover = command.enabled }
            publishLive()
            return environment
        }
        router.register(SettingsCommands.SetPlanLimitThreshold.self) { [unowned self] command in
            try updateSettings { $0.planLimitThreshold = PlanLimitGuard.clampThreshold(command.threshold) }
            publishLive()
            return environment
        }
        router.register(SettingsCommands.ReportProviderLimit.self) { [unowned self] command in
            if let until = command.until, until > .now {
                runtime.markProviderLimited(command.provider, until: until, reason: command.reason)
            } else {
                runtime.clearProviderLimit(command.provider)
            }
            publishLive()
            return Done()
        }
        router.register(SettingsCommands.Get.self) { [unowned self] _ in settings }
        router.register(SettingsCommands.SaveAPIKey.self) { [unowned self] command in
            let key = command.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { throw CommandFailure(code: .invalidArguments, message: "The API key is empty.") }
            try secrets.write(key, for: .anthropicAPIKey)
            return await checkEnvironment()
        }
        router.register(SettingsCommands.RemoveAPIKey.self) { [unowned self] _ in
            try secrets.delete(.anthropicAPIKey)
            return await checkEnvironment()
        }
        router.register(SettingsCommands.SignInAntigravity.self) { [unowned self] _ in
            try await signInAntigravity()
        }
        router.register(SettingsCommands.SignOutAntigravity.self) { [unowned self] _ in
            try await signOutAntigravity()
        }
        router.register(SettingsCommands.CheckEnvironment.self) { [unowned self] _ in
            await checkEnvironment()
        }
        router.register(SettingsCommands.Status.self) { [unowned self] _ in status() }
        router.register(SettingsCommands.Shutdown.self) { [unowned self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                await self?.stop()
            }
            return Done()
        }
        router.register(SettingsCommands.ResetAllData.self) { [unowned self] command in
            guard command.confirm == SettingsCommands.ResetAllData.confirmation else {
                throw CommandFailure(code: .invalidArguments, message: "Clearing all Saturn data needs confirm set to \(SettingsCommands.ResetAllData.confirmation). Nothing was deleted.")
            }
            do {
                try DataReset.refuseDangerous(paths.root.standardizedFileURL)
            } catch {
                throw CommandFailure(code: .failed, message: error.localizedDescription)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                await self?.resetAllData()
            }
            return .init(ok: true)
        }
    }
}

@MainActor
final class PluginSkillRefreshTracker {
    struct Key: Hashable {
        let daemonID: DaemonID
        let projectID: Int64
    }

    struct Signature: Equatable {
        let settingsData: Data?
        let localSettingsData: Data?
    }

    private struct Entry {
        let signature: Signature
        let fetchedAt: ContinuousClock.Instant
    }

    static let shared = PluginSkillRefreshTracker()
    static let ttl: Duration = .seconds(300)

    private var entries: [Key: Entry] = [:]
    private var inFlight: Set<Key> = []

    static func enabledPluginsSignature(in repository: URL) -> Signature? {
        let settingsURL = repository.appending(path: SkillPluginInstaller.settingsPath)
        let localSettingsURL = repository.appending(path: ".claude/settings.local.json")
        let settingsData = try? Data(contentsOf: settingsURL)
        let localSettingsData = try? Data(contentsOf: localSettingsURL)
        guard hasEnabledPlugins(settingsData) || hasEnabledPlugins(localSettingsData) else { return nil }
        return Signature(settingsData: settingsData, localSettingsData: localSettingsData)
    }

    private static func hasEnabledPlugins(_ data: Data?) -> Bool {
        guard let data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let enabled = json["enabledPlugins"] else { return false }
        if let dict = enabled as? [String: Any] {
            return dict.values.contains { ($0 as? Bool) != false }
        }
        if let list = enabled as? [Any] {
            return !list.isEmpty
        }
        return false
    }

    func beginRefreshIfStale(daemonID: DaemonID, projectID: Int64, signature: Signature, now: ContinuousClock.Instant) -> Bool {
        let key = Key(daemonID: daemonID, projectID: projectID)
        guard !inFlight.contains(key) else { return false }
        if let entry = entries[key], entry.signature == signature, now - entry.fetchedAt < Self.ttl {
            return false
        }
        inFlight.insert(key)
        return true
    }

    func finishRefresh(daemonID: DaemonID, projectID: Int64, signature: Signature, succeeded: Bool, now: ContinuousClock.Instant) {
        let key = Key(daemonID: daemonID, projectID: projectID)
        inFlight.remove(key)
        if succeeded {
            entries[key] = Entry(signature: signature, fetchedAt: now)
        }
    }

    func clear(daemonID: DaemonID, projectID: Int64) {
        let key = Key(daemonID: daemonID, projectID: projectID)
        entries.removeValue(forKey: key)
        inFlight.remove(key)
    }
}
