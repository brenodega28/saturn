import Foundation

public enum AgentCLICommands {
    public struct List: DaemonCommand {
        public static let name = "agentCLIs.list"
        public typealias Response = AgentCLIList
        public init() {}
    }

    public struct Check: DaemonCommand {
        public static let name = "agentCLIs.check"
        public typealias Response = AgentCLIList
        public init() {}
    }

    public struct Update: DaemonCommand {
        public static let name = "agentCLIs.update"
        public typealias Response = AgentCLIUpdateResult
        public var provider: String
        public init(provider: String) { self.provider = provider }
        public init(provider: AgentCLI.Provider) { self.provider = provider.rawValue }
    }
}

public struct AgentCLIList: Codable, Sendable, Hashable {
    public var agents: [AgentCLI]
    public init(agents: [AgentCLI]) { self.agents = agents }
}

public struct AgentCLIUpdateResult: Codable, Sendable, Hashable {
    public var agent: AgentCLI
    public init(agent: AgentCLI) { self.agent = agent }
}
