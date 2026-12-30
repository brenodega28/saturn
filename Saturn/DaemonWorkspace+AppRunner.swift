import AppKit
import SaturnCore
import Foundation

struct RunTarget: Identifiable, Hashable {
    static let mainID = "main"

    let id: String
    let branch: String
    let who: String
    let folder: URL
    let port: Int?
    let agent: Agent?

    var isMain: Bool { agent == nil }
    var instanceName: String { isMain ? Self.mainID : branch }
}

extension AppInstance {
    var runState: AppRunState {
        switch state {
        case .starting: .starting
        case .running: .running(ports: ports, since: startedAt ?? .now)
        case .stopped: .stopped(exitCode: exitCode)
        case .failed: .failed(error ?? "")
        }
    }

    var standardizedDirectory: String { URL(fileURLWithPath: directory).standardizedFileURL.path }
}

extension DaemonWorkspace {
    func runTargets(in project: Project) -> [RunTarget] {
        let home = (project.path as NSString).abbreviatingWithTildeInPath
        let main = RunTarget(
            id: RunTarget.mainID,
            branch: state(for: project).branch ?? "main",
            who: "Your checkout · \(home)",
            folder: project.url,
            port: project.settings.basePort,
            agent: nil
        )
        let chatID = selectedRequest(in: project)?.id
        let runIDs = Set(chatID.map { (try? database.runs(taskId: $0)) ?? [] }?.compactMap(\.id) ?? [])
        let workers = ChatWorktrees.agents(agentSessions(in: project).map(\.agent), inChat: chatID, runIDs: runIDs)
            .compactMap { agent -> RunTarget? in
                guard let id = agent.id, let worktree = agent.worktreeURL else { return nil }
                return RunTarget(
                    id: "agent-\(id)",
                    branch: agent.branch ?? worktree.lastPathComponent,
                    who: "\(displayName(of: agent, in: project)) · worktree \(Self.place(of: worktree, in: project))",
                    folder: worktree,
                    port: agent.port,
                    agent: agent
                )
            }
        return [main] + workers
    }

    static func place(of worktree: URL, in project: Project) -> String {
        let root = project.url.standardizedFileURL.path
        let path = worktree.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return (path as NSString).abbreviatingWithTildeInPath }
        return String(path.dropFirst(root.count + 1))
    }

    func selectedRunTarget(in project: Project) -> RunTarget {
        let targets = runTargets(in: project)
        if let id = project.id, let chosen = runTargetSelections[id], let target = targets.first(where: { $0.id == chosen }) {
            return target
        }
        if let target = targets.first(where: { isRunning($0, in: project) }) {
            return target
        }
        return targets[0]
    }

    func selectRunTarget(_ target: RunTarget, in project: Project) {
        guard let id = project.id else { return }
        runTargetSelections[id] = target.id
    }

    func appRunner(for project: Project) -> AppRunner? {
        project.id.flatMap { appRunners[$0] }
    }

    func runCommand(for project: Project, in folder: URL? = nil) -> DetectedRunCommand? {
        RunCommandDetector.resolve(override: project.settings.runCommand, in: project.isRemote ? project.filesRoot : folder ?? project.url)
    }

    func usesOrbit(_ project: Project) -> Bool {
        !project.isRemote && !connection.isRemote
    }

    func instances(in project: Project) -> [AppInstance] {
        project.id.flatMap { appInstances[$0] } ?? []
    }

    func activeInstances(in project: Project) -> [AppInstance] {
        instances(in: project).filter(\.isActive)
    }

    func instance(for target: RunTarget, in project: Project) -> AppInstance? {
        let all = instances(in: project)
        let directory = target.folder.standardizedFileURL.path
        return all.first { $0.standardizedDirectory == directory } ?? all.first { $0.name == target.instanceName }
    }

    func displayInstances(in project: Project) -> [AppInstance] {
        let targets = runTargets(in: project)
        return instances(in: project).map { instance in
            guard instance.branch == nil else { return instance }
            var filled = instance
            filled.branch = targets.first { $0.folder.standardizedFileURL.path == instance.standardizedDirectory }?.branch
            return filled
        }
    }

    func hasActiveApp(in project: Project) -> Bool {
        usesOrbit(project) ? !activeInstances(in: project).isEmpty : appRunner(for: project)?.isActive ?? false
    }

    func isRunning(_ target: RunTarget, in project: Project) -> Bool {
        usesOrbit(project) ? instance(for: target, in: project)?.isActive ?? false : appRunner(for: project)?.isRunning(in: target.folder) ?? false
    }

    func appState(for target: RunTarget, in project: Project) -> AppRunState {
        usesOrbit(project) ? instance(for: target, in: project)?.runState ?? .idle : appRunner(for: project)?.state ?? .idle
    }

    func appPort(in project: Project) -> Int? {
        usesOrbit(project) ? activeInstances(in: project).lazy.compactMap(\.ports.first).first : appRunner(for: project)?.state.ports.first
    }

    func appLabel(for target: RunTarget, in project: Project) -> String? {
        if usesOrbit(project) { return instance(for: target, in: project).flatMap { $0.isActive ? $0.command : nil } }
        let runner = appRunner(for: project)
        return runner?.isActive == true ? runner?.label : nil
    }

    func startApp(_ target: RunTarget, in project: Project) async {
        guard let id = project.id, let command = runCommand(for: project, in: target.folder) else { return }
        if usesOrbit(project) {
            let request = SaturnCore.AppCommands.Start(projectID: id, name: target.instanceName, command: command.command, directory: target.folder.path, port: target.port)
            if let started = await self.command("Couldn’t run \(project.name)", request) { upsert(started, in: id) }
            return
        }
        let runner: AppRunner
        if let existing = appRunners[id] {
            runner = existing
        } else {
            runner = AppRunner(projectId: id, log: app.activityLog, environment: [:])
            appRunners[id] = runner
        }
        runner.environment = AppRunner.environment(from: app.locator.environment())
        if project.isRemote || connection.isRemote {
            do {
                runner.remote = try await appRunnerHost(for: project)
            } catch {
                alert = AppAlert(title: "Couldn’t run \(project.name) on \(project.location)", message: error.localizedDescription)
                return
            }
        } else {
            runner.remote = nil
        }
        await runner.start(command: command.command, label: command.label, in: target.folder, branch: target.branch, port: target.port)
    }

    func stopApp(in project: Project) async {
        if usesOrbit(project) {
            await stopApps(in: project)
        } else {
            await appRunner(for: project)?.stop()
        }
    }

    func stopApp(_ target: RunTarget, in project: Project) async {
        guard usesOrbit(project) else { return await stopApp(in: project) }
        await stopInstance(named: target.instanceName, in: project)
    }

    func stopApps(in project: Project) async {
        for instance in activeInstances(in: project) {
            await stopInstance(named: instance.name, in: project)
        }
    }

    func stopInstance(named name: String, in project: Project) async {
        guard let id = project.id else { return }
        if let stopped = await command("Couldn’t stop \(name)", SaturnCore.AppCommands.Stop(projectID: id, name: name)) { upsert(stopped, in: id) }
    }

    func stopApp(runningIn worktree: URL) async {
        for runner in appRunners.values where runner.isRunning(in: worktree) {
            await runner.stop()
        }
        let path = worktree.standardizedFileURL.path
        for (projectId, list) in appInstances {
            for instance in list where instance.isActive && instance.standardizedDirectory == path {
                if let stopped = await command("Couldn’t stop \(instance.name)", SaturnCore.AppCommands.Stop(projectID: projectId, name: instance.name)) {
                    upsert(stopped, in: projectId)
                }
            }
        }
    }

    func stopAllAppsImmediately() {
        for runner in appRunners.values {
            runner.stopImmediately()
        }
    }

    func upsert(_ instance: AppInstance, in projectId: Int64) {
        var list = appInstances[projectId] ?? []
        if let index = list.firstIndex(where: { $0.name == instance.name }) {
            list[index] = instance
        } else {
            list.append(instance)
        }
        appInstances[projectId] = list
    }

    func appInstancesChanged(projectId: Int64, instances: [AppInstance]) {
        appInstances[projectId] = instances
        guard let project = project(withID: projectId) else { return }
        Task { await refreshAppLogs(in: project) }
    }

    func loadAppInstances(force: Bool) async {
        guard isConnected, !isRemote else { return }
        let projects = openProjects + [globalProject].compactMap(\.self)
        for project in projects where !project.isRemote {
            guard let id = project.id, force || appInstances[id] == nil else { continue }
            if let list = try? await send(SaturnCore.AppCommands.List(projectID: id)) { appInstances[id] = list }
        }
    }

    func refreshAppLogs(in project: Project) async {
        guard usesOrbit(project), let id = project.id else { return }
        let target = selectedRunTarget(in: project)
        guard let instance = instance(for: target, in: project),
              let lines = try? await send(SaturnCore.AppCommands.Logs(projectID: id, name: instance.name, limit: AppRunner.logLimit)) else { return }
        let floor = appLogClearedAt[id]
        appLogs[id, default: [:]][instance.name] = lines.enumerated().compactMap { index, line in
            guard floor.map({ line.date > $0 }) ?? true else { return nil }
            return LogEntry(id: index, date: line.date, level: line.isError ? .error : .info, source: AppRunner.logSource, projectId: id, message: line.text)
        }
    }

    func openRunningApp(port: Int) {
        guard let url = URL(string: "http://localhost:\(port)") else { return }
        NSWorkspace.shared.open(url)
    }

    func appOutput(in project: Project) -> [LogEntry] {
        guard let id = project.id else { return [] }
        if usesOrbit(project) { return appLogs[id]?[selectedRunTarget(in: project).instanceName] ?? [] }
        return app.activityLog.entries.filter { $0.source == AppRunner.logSource && $0.projectId == id }
    }

    func clearAppOutput(in project: Project) {
        if usesOrbit(project), let id = project.id {
            appLogClearedAt[id] = .now
            appLogs[id] = [:]
            return
        }
        app.activityLog.clear()
    }

    func chatChecks(for chat: Chat, run: Run?) -> ChatChecks {
        let steps = run?.id.flatMap { try? database.runSteps(runId: $0) } ?? []
        let hold = run?.id.flatMap { connection.holds[$0] }
        let hasWorkers = !(chat.id.map { (try? database.requestAgents(taskId: $0)) ?? [] } ?? []).isEmpty || run != nil
        return ChatChecks.make(run: run, pipeline: run.map(runPipeline), steps: steps, hold: hold, hasWorkers: hasWorkers)
    }
}
