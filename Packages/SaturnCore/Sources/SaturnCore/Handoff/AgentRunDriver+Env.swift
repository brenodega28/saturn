import Foundation

@MainActor
public protocol EnvToolHost: AnyObject {
    func listEnv(projectId: Int64) throws -> [EnvVariable]
    func requestEnv(projectId: Int64, name: String, reason: String, requestedBy: String?) throws -> EnvVariable
}

extension AgentRunDriver {
    static let envToolsRefusal = "Only the Commander, Pilots and crew of a project can see its environment variables."

    func envTools(for agent: Agent) -> Set<HandoffTool> {
        guard agent.runId != nil || (agent.ownsChat && agent.taskId != nil), isProjectAgent(agent) else { return [] }
        return HandoffTool.envTools
    }

    func runEnvTool(_ action: EnvToolAction, from agent: Agent) throws -> String {
        guard isProjectAgent(agent) else { throw HandoffError.notAllowed(Self.envToolsRefusal) }
        guard let envHost else { throw HandoffError.notAllowed("Saturn can’t read this project’s environment here.") }
        switch action {
        case .list:
            return Self.describe(try envHost.listEnv(projectId: agent.projectId))
        case .request(let name, let reason):
            let variable = try envHost.requestEnv(projectId: agent.projectId, name: name, reason: reason, requestedBy: agent.name)
            let status = variable.hasValue ? " It already has a value; the user can replace it." : ""
            return "Asked the user for a value for \(variable.name) in the Commander chat.\(status) Its value reaches the setup script, checks and apps, never agents. Don’t wait for it in this turn."
        }
    }

    func isProjectAgent(_ agent: Agent) -> Bool {
        (try? runtime.database.project(id: agent.projectId))??.kind == .project
    }

    static func describe(_ variables: [EnvVariable]) -> String {
        guard !variables.isEmpty else { return "This project has no environment variables yet. Ask for one with request_env_var." }
        return variables.map { variable in
            let state = variable.hasValue ? "has a value" : "no value"
            return "\(variable.name): \(state)" + (variable.requested ? ", requested" : "")
        }.joined(separator: "\n")
    }
}
