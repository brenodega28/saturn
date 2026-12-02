import SaturnCore

struct DefinedAgent: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: AgentKind
    let model: String
    let description: String
    let skills: [String]
    let role: RoleDefinition
    let profileID: String?
    let permissionMode: PermissionMode

    var isProfile: Bool { profileID != nil }

    var appearance: RoleAppearance { RoleAppearance(role: role) }
    var summary: String { description.isEmpty ? kind.name : description }

    init(role: RoleDefinition) {
        id = role.id
        name = role.name
        kind = role.kind
        model = role.model
        description = role.description
        skills = role.skills
        self.role = role
        profileID = nil
        permissionMode = role.permissionMode
    }

    init(profile: AgentProfile, role: RoleDefinition) {
        id = "profile:\(profile.id)"
        name = profile.name
        kind = profile.kind
        model = profile.model ?? role.model
        description = profile.description
        skills = profile.skills
        self.role = role
        profileID = profile.id
        permissionMode = profile.permissionMode
    }

    static func list(_ config: ProjectConfig) -> [DefinedAgent] {
        let replaced = config.replacedKinds
        let roles = config.roles
            .filter { !replaced.contains($0.kind) }
            .sorted { kindOrder($0.kind) < kindOrder($1.kind) }
        let profiles = config.agents.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return roles.map(DefinedAgent.init(role:)) + profiles.map { DefinedAgent(profile: $0, role: config.role(for: $0.kind)) }
    }

    private static func kindOrder(_ kind: AgentKind) -> Int {
        AgentKind.allCases.firstIndex(of: kind) ?? AgentKind.allCases.count
    }
}

extension DaemonWorkspace {
    func definedAgents(in project: Project) -> [DefinedAgent] {
        DefinedAgent.list(config(for: project))
    }
}
