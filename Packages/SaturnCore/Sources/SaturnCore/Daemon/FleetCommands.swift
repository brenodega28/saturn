import Foundation

public enum RemoteAccessCommands {
    public struct Status: DaemonCommand {
        public static let name = "remote.status"
        public typealias Response = RemoteAccessStatus
        public init() {}
    }

    public struct SetEnabled: DaemonCommand {
        public static let name = "remote.setEnabled"
        public typealias Response = RemoteAccessStatus
        public var enabled: Bool
        public var port: Int?
        public init(enabled: Bool, port: Int? = nil) {
            self.enabled = enabled
            self.port = port
        }
    }

    public struct BeginPairing: DaemonCommand {
        public static let name = "remote.beginPairing"
        public typealias Response = RemotePairing
        public init() {}
    }

    public struct Revoke: DaemonCommand {
        public static let name = "remote.revoke"
        public var deviceID: UUID
        public init(deviceID: UUID) { self.deviceID = deviceID }
    }
}

public enum FleetCommands {
    public struct Register: DaemonCommand {
        public static let name = "fleet.register"
        public var destination: String
        public init(destination: String) { self.destination = destination }
    }

    public struct Unregister: DaemonCommand {
        public static let name = "fleet.unregister"
        public var destination: String
        public init(destination: String) { self.destination = destination }
    }

    public struct List: DaemonCommand {
        public static let name = "fleet.list"
        public typealias Response = [FleetHostStatus]
        public init() {}
    }

    public struct Relay: DaemonCommand {
        public static let name = "fleet.relay"
        public typealias Response = RelayedResult
        public var target: DaemonID
        public var command: String
        public var args: JSONValue
        public var origin: DaemonID?

        public init(target: DaemonID, command: String, args: JSONValue, origin: DaemonID? = nil) {
            self.target = target
            self.command = command
            self.args = args
            self.origin = origin
        }
    }
}

public struct RelayedResult: Codable, Sendable {
    public var ok: JSONValue?
    public var error: CommandFailure?

    public init(ok: JSONValue? = nil, error: CommandFailure? = nil) {
        self.ok = ok
        self.error = error
    }
}

public struct FleetHostStatus: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable {
        case connecting
        case connected
        case disconnected
    }

    public var destination: String
    public var name: String?
    public var daemon: DaemonID?
    public var state: State
    public var error: String?

    public init(destination: String, name: String? = nil, daemon: DaemonID? = nil, state: State, error: String? = nil) {
        self.destination = destination
        self.name = name
        self.daemon = daemon
        self.state = state
        self.error = error
    }
}

public struct TaskOriginRef: Codable, Sendable, Hashable {
    public var daemon: DaemonID
    public var chatId: Int64
    public var name: String?

    public init(daemon: DaemonID, chatId: Int64, name: String? = nil) {
        self.daemon = daemon
        self.chatId = chatId
        self.name = name
    }
}

public struct CreatedTask: Codable, Sendable, Hashable {
    public var taskId: Int64
    public var title: String?
    public init(taskId: Int64, title: String? = nil) {
        self.taskId = taskId
        self.title = title
    }
}

public struct RemoteTaskSummary: Codable, Sendable, Hashable {
    public var taskId: Int64
    public var projectId: Int64
    public var title: String
    public var status: String
    public var stage: String
    public var step: String?
    public var report: String?
    public var cost: Double
    public var machine: TaskMachine?

    public init(
        taskId: Int64, projectId: Int64, title: String, status: String, stage: String, step: String? = nil, report: String? = nil, cost: Double = 0,
        machine: TaskMachine? = nil
    ) {
        self.taskId = taskId
        self.projectId = projectId
        self.title = title
        self.status = status
        self.stage = stage
        self.step = step
        self.report = report
        self.cost = cost
        self.machine = machine
    }
}

public struct TaskMachine: Codable, Sendable, Hashable {
    public var daemonID: String
    public var name: String

    public init(daemonID: String, name: String) {
        self.daemonID = daemonID
        self.name = name
    }
}

extension ChatCommands {
    public struct CreateTaskFromSpec: DaemonCommand {
        public static let name = "chat.createTaskFromSpec"
        public typealias Response = CreatedTask
        public var projectId: Int64
        public var spec: String
        public var workers: [SpecWorker]?
        public var origin: TaskOriginRef
        public init(projectId: Int64, spec: String, workers: [SpecWorker]? = nil, origin: TaskOriginRef) {
            self.projectId = projectId
            self.spec = spec
            self.workers = workers
            self.origin = origin
        }
    }

    public struct TaskSummaries: DaemonCommand {
        public static let name = "chat.taskSummaries"
        public typealias Response = [RemoteTaskSummary]
        public var taskIds: [Int64]
        public init(taskIds: [Int64]) { self.taskIds = taskIds }
    }

    public struct MessageTask: DaemonCommand {
        public static let name = "chat.messageTask"
        public var taskId: Int64
        public var message: String
        public init(taskId: Int64, message: String) {
            self.taskId = taskId
            self.message = message
        }
    }
}
