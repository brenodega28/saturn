import Foundation

@MainActor
public protocol ProjectManagementHost: AnyObject {
    func performProjectAction(_ action: ProjectAction, on project: Project?) async throws -> String
}

extension AgentRunDriver {
    func manageProject(_ action: ProjectAction, from agent: Agent) throws -> String {
        guard agent.id != nil else { throw HandoffError.notAllowed(Self.projectToolsRefusal) }
        let project = try projectTarget(for: action, agent: agent)
        try Self.preflight(action)
        return try askOnce(.manageProjects, text: action.cardText(project: project), agent: agent) { driver in
            try await driver.runProjectAction(action, projectId: project?.id)
        }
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

    func runProjectAction(_ action: ProjectAction, projectId: Int64?) async throws -> String {
        guard let projectHost else { return "The user allowed it, but Saturn can’t manage projects here. Nothing changed." }
        let project = try projectId.map { id in
            guard let project = try runtime.database.project(id: id) else { throw HandoffError.notAllowed("That project no longer exists in Saturn.") }
            return project
        }
        return try await projectHost.performProjectAction(action, on: project)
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
