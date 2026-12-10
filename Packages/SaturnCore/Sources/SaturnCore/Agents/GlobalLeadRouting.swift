import Foundation

public struct ProjectListing: Codable, Sendable, Hashable {
    public var id: Int64
    public var name: String
    public var path: String
    public var host: String?

    public init(_ project: Project) {
        self.id = project.id ?? 0
        self.name = project.name
        self.path = project.path
        self.host = project.host
    }

    enum CodingKeys: String, CodingKey {
        case id, name, path, host
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(path, forKey: .path)
        try container.encode(host, forKey: .host)
    }
}

public enum GlobalTargets {
    public static func taskProjects(_ database: AppDatabase) throws -> [Project] {
        try database.openProjects().filter { !$0.isRemote }
    }

    public static func resolve(_ reference: String?, in database: AppDatabase) throws -> Project {
        let projects = try taskProjects(database)
        guard let reference = reference?.trimmingCharacters(in: .whitespacesAndNewlines), !reference.isEmpty else {
            throw HandoffError.notAllowed("Name the project this task runs in: pass `project` (its name or id). " + openList(projects))
        }
        if let match = projects.first(where: { String($0.id ?? -1) == reference })
            ?? projects.first(where: { $0.name.caseInsensitiveCompare(reference) == .orderedSame }) {
            return match
        }
        let remote = try database.openProjects().first { $0.isRemote && ($0.name.caseInsensitiveCompare(reference) == .orderedSame || String($0.id ?? -1) == reference) }
        if let remote {
            throw HandoffError.notAllowed("“\(remote.name)” is on \(remote.host ?? "another host"); the global Lead can’t create tasks there yet. " + openList(projects))
        }
        throw HandoffError.notAllowed("There’s no open project “\(reference)” on this Mac. " + openList(projects))
    }

    static func openList(_ projects: [Project]) -> String {
        guard !projects.isEmpty else { return "No projects are open on this Mac; ask the user to open one first." }
        return "Open projects: " + projects.map { "\($0.name) (id \($0.id ?? 0), \($0.path))" }.joined(separator: "; ") + "."
    }
}

extension AgentWorkflowDriver {
    func isGlobal(_ chat: Chat) -> Bool {
        (try? runtime.database.project(id: chat.projectId))??.isGlobal == true
    }

    func globalChat(of agent: Agent) -> Chat? {
        mainChat(of: agent).flatMap { isGlobal($0) ? $0 : nil }
    }

    func specTarget(_ reference: String?, for agent: Agent) throws -> Project? {
        guard globalChat(of: agent) != nil else {
            guard reference == nil else {
                throw HandoffError.notAllowed("`project` only works in the global Lead chat. This chat’s specs always run in its own project; leave `project` out.")
            }
            return nil
        }
        if let remote = try remoteTasks?.remoteTarget(reference, local: try GlobalTargets.taskProjects(runtime.database)) { return remote }
        return try GlobalTargets.resolve(reference, in: runtime.database)
    }

    func listProjects(from agent: Agent) throws -> String {
        guard globalChat(of: agent) != nil else { throw HandoffError.notAllowed("Only the global Lead lists projects.") }
        let listing = try GlobalTargets.taskProjects(runtime.database).map(ProjectListing.init) + (remoteTasks?.remoteProjectListings() ?? [])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(listing), as: UTF8.self)
    }
}
