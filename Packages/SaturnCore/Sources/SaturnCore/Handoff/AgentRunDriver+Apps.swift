import Foundation

@MainActor
public protocol AppToolHost: AnyObject {
    func listApps(projectId: Int64) -> [AppInstance]
    func startApp(projectId: Int64, name: String, command: String?, directory: String?, port: Int?) async throws -> AppInstance
    func stopApp(projectId: Int64, name: String) async throws -> AppInstance
    func appLogs(projectId: Int64, name: String, limit: Int?) throws -> [AppLogLine]
}

struct PendingAppAction {
    var action: AppToolAction
    var projectId: Int64
    var agentId: Int64
}

extension AgentRunDriver {
    static let appToolsRefusal = "Only a project’s Commander runs its apps."

    func runAppTool(_ action: AppToolAction, from agent: Agent) async throws -> String {
        let project = try appProject(for: action, agent: agent)
        guard let projectId = project.id, let agentId = agent.id else { throw HandoffError.notAllowed(Self.appToolsRefusal) }
        guard let appHost else { throw HandoffError.notAllowed("Saturn can’t run apps here.") }
        switch action {
        case .list:
            return Self.describe(appHost.listApps(projectId: projectId), project: project)
        case .logs(let name, let lines, _):
            let logs = try appHost.appLogs(projectId: projectId, name: name, limit: lines)
            return Self.describe(logs, name: name)
        case .start, .stop:
            let text = action.cardText(project: project.name)
            let request = try runtime.requestOnce(.runApps, text: text, agent: agent)
            if let id = request.id { pendingAppActions[id] = PendingAppAction(action: action, projectId: projectId, agentId: agentId) }
            return "Saturn asked the user: \(text) Nothing happens until they answer. End your turn now; Saturn messages you with the result or the denial."
        }
    }

    func appProject(for action: AppToolAction, agent: Agent) throws -> Project {
        guard let chat = mainChat(of: agent), !isGlobal(chat) else { throw HandoffError.notAllowed(Self.appToolsRefusal) }
        guard let own = try runtime.database.project(id: chat.projectId) else { throw HandoffError.notAllowed("This chat’s project is gone.") }
        if let reference = action.projectReference,
           reference != String(own.id ?? -1), reference.caseInsensitiveCompare(own.name) != .orderedSame {
            throw HandoffError.notAllowed("A Commander runs only its own project’s apps (“\(own.name)”), not “\(reference)”’s. Leave `project` out, or ask the user to use that project’s Commander chat.")
        }
        return own
    }

    func onceAnswered(_ request: PermissionRequest, decision: PermissionDecision) {
        switch request.capability {
        case .manageProjects: projectActionAnswered(request, decision: decision)
        case .runApps: appActionAnswered(request, decision: decision)
        default: break
        }
    }

    func appActionAnswered(_ request: PermissionRequest, decision: PermissionDecision) {
        guard let id = request.id else { return }
        let pending = pendingAppActions.removeValue(forKey: id)
        let agentId = pending?.agentId ?? request.agentId
        guard decision == .allow else {
            tellAgent(agentId, "The user said no to: \(request.request) Nothing was started or stopped. Don’t retry it unless the user asks.")
            return
        }
        guard let pending else {
            tellAgent(agentId, "The user allowed “\(request.request)”, but Saturn restarted since you asked and no longer has the request. Nothing changed; call the tool again if it’s still needed.")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let reply = await self.runAppAction(pending)
            self.tellAgent(agentId, reply)
        }
    }

    func runAppAction(_ pending: PendingAppAction) async -> String {
        guard let appHost else { return "The user allowed it, but Saturn can’t run apps here. Nothing changed." }
        do {
            switch pending.action {
            case .start(let name, let command, let directory, let port, _):
                let instance = try await appHost.startApp(projectId: pending.projectId, name: name, command: command, directory: directory, port: port)
                return "The user allowed it. " + Self.describe(instance) + " Check it with list_apps or app_logs."
            case .stop(let name, _):
                let instance = try await appHost.stopApp(projectId: pending.projectId, name: name)
                return "The user allowed it. " + Self.describe(instance)
            case .list, .logs:
                return "Nothing to do."
            }
        } catch {
            return "The user allowed it, but it failed: \(error.localizedDescription) Nothing else changed."
        }
    }

    func tellAgent(_ agentId: Int64, _ text: String) {
        guard let agent = try? runtime.database.agent(id: agentId) else { return }
        runtime.session(for: agent)?.send(text)
    }

    static func describe(_ instances: [AppInstance], project: Project) -> String {
        guard !instances.isEmpty else { return "No apps of \(project.name) have run since Saturn started." }
        return instances.map(describe).joined(separator: "\n")
    }

    static func describe(_ instance: AppInstance) -> String {
        var parts = ["“\(instance.name)” is \(instance.state.rawValue): `\(instance.command)` in \(instance.directory)"]
        if let branch = instance.branch, !branch.isEmpty { parts.append("branch \(branch)") }
        if !instance.ports.isEmpty { parts.append("ports " + instance.ports.map { "http://localhost:\($0)" }.joined(separator: ", ")) }
        if let code = instance.exitCode { parts.append("exit code \(code)") }
        if let error = instance.error { parts.append(error) }
        return parts.joined(separator: " · ") + "."
    }

    static func describe(_ logs: [AppLogLine], name: String) -> String {
        guard !logs.isEmpty else { return "“\(name)” hasn’t printed anything yet." }
        return logs.map { ($0.isError ? "! " : "") + $0.text }.joined(separator: "\n")
    }
}
