import Foundation

public enum EnvCommands {
    public struct VariableList: Codable, Sendable, Hashable {
        public var variables: [EnvVariable]
        public init(variables: [EnvVariable]) { self.variables = variables }
    }

    public struct VariableResult: Codable, Sendable, Hashable {
        public var variable: EnvVariable
        public init(variable: EnvVariable) { self.variable = variable }
    }

    public struct List: DaemonCommand {
        public static let name = "env.list"
        public typealias Response = VariableList
        public var projectId: Int64
        public init(projectId: Int64) { self.projectId = projectId }
    }

    public struct Request: DaemonCommand {
        public static let name = "env.request"
        public typealias Response = VariableResult
        public var projectId: Int64
        public var name: String
        public var reason: String
        public init(projectId: Int64, name: String, reason: String) {
            self.projectId = projectId
            self.name = name
            self.reason = reason
        }
    }

    public struct Touch: DaemonCommand {
        public static let name = "env.touch"
        public typealias Response = VariableResult
        public var projectId: Int64
        public var name: String
        public init(projectId: Int64, name: String) {
            self.projectId = projectId
            self.name = name
        }
    }
}
