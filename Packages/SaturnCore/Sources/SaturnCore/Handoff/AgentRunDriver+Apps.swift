import Foundation

@MainActor
public protocol AppToolHost: AnyObject {
    func listApps(projectId: Int64) -> [AppInstance]
    func startApp(projectId: Int64, name: String, command: String?, directory: String?, port: Int?) async throws -> AppInstance
    func stopApp(projectId: Int64, name: String) async throws -> AppInstance
    func appLogs(projectId: Int64, name: String, limit: Int?) throws -> [AppLogLine]
}

extension AgentRunDriver {
    static let appToolsRefusal = "Only a project’s Commander runs its apps."

    func runAppTool(_ action: AppToolAction, from agent: Agent) async throws -> String {
        let project = try appProject(for: action, agent: agent)
        guard let projectId = project.id, agent.id != nil else { throw HandoffError.notAllowed(Self.appToolsRefusal) }
        guard let appHost else { throw HandoffError.notAllowed("Saturn can’t run apps here.") }
        switch action {
        case .list:
            return Self.describe(appHost.listApps(projectId: projectId), project: project)
        case .logs(let name, let lines, _):
            let logs = try appHost.appLogs(projectId: projectId, name: name, limit: lines)
            return Self.describe(logs, name: name)
        case .start, .stop:
            return try askOnce(.runApps, text: action.cardText(project: project.name), agent: agent) { driver in
                try await driver.runAppAction(action, projectId: projectId)
            }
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

    func runAppAction(_ action: AppToolAction, projectId: Int64) async throws -> String {
        guard let appHost else { return "The user allowed it, but Saturn can’t run apps here. Nothing changed." }
        switch action {
        case .start(let name, let command, let directory, let port, _):
            let instance = try await appHost.startApp(projectId: projectId, name: name, command: command, directory: directory, port: port)
            return "The user allowed it. " + Self.describe(instance) + " Check it with list_apps or app_logs."
        case .stop(let name, _):
            let instance = try await appHost.stopApp(projectId: projectId, name: name)
            return "The user allowed it. " + Self.describe(instance)
        case .list, .logs:
            return "Nothing to do."
        }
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
