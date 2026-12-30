import Foundation

@MainActor
public protocol ProjectManagementHost: AnyObject {
    func performProjectAction(_ action: ProjectAction, on project: Project?) async throws -> String
}

struct PendingProjectAction {
    var action: ProjectAction
    var projectId: Int64?
    var agentId: Int64
}

extension AgentRunDriver {
    func manageProject(_ action: ProjectAction, from agent: Agent) throws -> String {
        guard let agentId = agent.id else { throw HandoffError.notAllowed(Self.projectToolsRefusal) }
        let project = try projectTarget(for: action, agent: agent)
        try Self.preflight(action)
        let text = action.cardText(project: project)
        let request = try runtime.requestOnce(.manageProjects, text: text, agent: agent)
        if let id = request.id { pendingProjectActions[id] = PendingProjectAction(action: action, projectId: project?.id, agentId: agentId) }
        return "Saturn asked the user: \(text) Nothing happens until they answer. End your turn now; Saturn messages you with the result or the denial."
    }

    func projectTarget(for action: ProjectAction, agent: Agent) throws -> Project? {
        if generalChat(of: agent) != nil {
            guard action.targetsExistingProject else { return nil }
            return try Self.resolveProject(action.projectReference, in: try GlobalTargets.taskProjects(runtime.database))
        }
        guard let chat = mainChat(of: agent) else { throw HandoffError.notAllowed(Self.projectToolsRefusal) }
        guard action.targetsExistingProject else {
            throw HandoffError.notAllowed("Only the General opens, clones or creates projects. Ask the user to do it from the General chat.")
        }
        guard let own = try runtime.database.project(id: chat.projectId) else { throw HandoffError.notAllowed("This chat’s project is gone.") }
        if let reference = action.projectReference?.trimmingCharacters(in: .whitespacesAndNewlines), !reference.isEmpty,
           reference != String(own.id ?? -1), reference.caseInsensitiveCompare(own.name) != .orderedSame {
            throw HandoffError.notAllowed("A Commander manages only its own project “\(own.name)”, not “\(reference)”. Leave `project` out, or ask the user to manage other projects from the General chat.")
        }
        return own
    }

    static let projectToolsRefusal = "Only the General and a project’s Commander manage projects."

    static func resolveProject(_ reference: String?, in projects: [Project]) throws -> Project {
        guard let reference = reference?.trimmingCharacters(in: .whitespacesAndNewlines), !reference.isEmpty else {
            throw HandoffError.notAllowed("Name the project: pass `project` (its name or id). " + GlobalTargets.openList(projects))
        }
        if let match = projects.first(where: { String($0.id ?? -1) == reference })
            ?? projects.first(where: { $0.name.caseInsensitiveCompare(reference) == .orderedSame }) {
            return match
        }
        throw HandoffError.notAllowed("There’s no open project “\(reference)” on this Mac. " + GlobalTargets.openList(projects))
    }

    static func preflight(_ action: ProjectAction) throws {
        switch action {
        case .open(let path):
            guard path.hasPrefix("/") || path.hasPrefix("~") else { throw HandoffError.notAllowed("Pass the folder’s absolute path.") }
        case .clone(_, let destination):
            guard destination.hasPrefix("/") || destination.hasPrefix("~") else { throw HandoffError.notAllowed("Pass the destination as an absolute path.") }
            if let folder = action.newFolder, FileManager.default.fileExists(atPath: folder.path) {
                throw HandoffError.notAllowed("\(folder.path) already exists. Choose another destination.")
            }
        case .create(let name, let parent):
            guard parent.hasPrefix("/") || parent.hasPrefix("~") else { throw HandoffError.notAllowed("Pass parent_directory as an absolute path.") }
            guard !name.contains("/"), name != ".", name != ".." else {
                throw HandoffError.notAllowed("“\(name)” isn’t a folder name. Pass a plain name without slashes.")
            }
            if let folder = action.newFolder, !ProjectCreation.isEmptyOrMissing(folder) {
                throw HandoffError.notAllowed("\(folder.path) already exists and isn’t empty. Choose another name or folder.")
            }
        case .rename(_, let name):
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw HandoffError.missing("name") }
        case .updateSettings, .close, .forget:
            break
        }
    }

    func projectActionAnswered(_ request: PermissionRequest, decision: PermissionDecision) {
        guard let id = request.id else { return }
        let pending = pendingProjectActions.removeValue(forKey: id)
        let agentId = pending?.agentId ?? request.agentId
        guard let pending else {
            if decision == .allow {
                tellAgent(agentId, "The user allowed “\(request.request)”, but Saturn restarted since you asked and no longer has the request. Nothing changed; call the tool again if it’s still needed.")
            } else {
                tellAgent(agentId, Self.projectDenial(request.request))
            }
            return
        }
        guard decision == .allow else {
            tellAgent(agentId, Self.projectDenial(request.request))
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let reply = await self.runProjectAction(pending)
            self.tellAgent(agentId, reply)
        }
    }

    func runProjectAction(_ pending: PendingProjectAction) async -> String {
        guard let projectHost else { return "The user allowed it, but Saturn can’t manage projects here. Nothing changed." }
        do {
            let project = try pending.projectId.map { id in
                guard let project = try runtime.database.project(id: id) else { throw HandoffError.notAllowed("That project no longer exists in Saturn.") }
                return project
            }
            return try await projectHost.performProjectAction(pending.action, on: project)
        } catch {
            return "The user allowed it, but it failed: \(error.localizedDescription) Nothing else changed."
        }
    }

    static func projectDenial(_ text: String) -> String {
        "The user said no to: \(text) Nothing changed. Don’t retry it unless the user asks."
    }

    func tellAgent(_ agentId: Int64, _ text: String) {
        guard let agent = try? runtime.database.agent(id: agentId) else { return }
        runtime.session(for: agent)?.send(runtime.projectRedactor(projectId: agent.projectId).redact(text))
    }
}

public enum ProjectCreation {
    public static func isEmptyOrMissing(_ folder: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else { return true }
        guard isDirectory.boolValue else { return false }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? ["?"]
        return entries.allSatisfy { $0 == ".DS_Store" }
    }
}
